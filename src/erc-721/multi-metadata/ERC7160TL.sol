// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC4906} from "@openzeppelin-contracts-5.6.1/interfaces/IERC4906.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {IERC20} from "@openzeppelin-contracts-5.6.1/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin-contracts-5.6.1/token/ERC20/utils/SafeERC20.sol";
import {
    ERC721Upgradeable,
    IERC165,
    IERC721
} from "@openzeppelin-contracts-upgradeable-5.6.1/token/ERC721/ERC721Upgradeable.sol";
import {OwnableAccessControlUpgradeable} from "../../lib/OwnableAccessControlUpgradeable.sol";
import {ERC2981TLUpgradeable} from "../../lib/ERC2981TLUpgradeable.sol";
import {ICreatorBase} from "../../interfaces/ICreatorBase.sol";
import {ICreatorToken} from "../../interfaces/ICreatorToken.sol";
import {IERC7160} from "../../interfaces/IERC7160.sol";
import {IStory} from "../../interfaces/IStory.sol";
import {ITLNftDelegationRegistry} from "../../interfaces/ITLNftDelegationRegistry.sol";
import {ITransferValidator} from "../../interfaces/ITransferValidator.sol";
import {IERC721TL} from "../IERC721TL.sol";
import {IERC721TLSupply} from "../IERC721TLSupply.sol";
import {IERC7160TL} from "./IERC7160TL.sol";

/// @title ERC7160TL.sol
/// @notice Sovereign ERC-7160 Creator Contract with Story Inscriptions
/// @dev A token's uri list (as returned by tokenURIs) is:
///        index 0: the uri set at mint (per-token uri or batch base uri / offset)
///        then every uri added for the token, in the order they were added.
///      The add function decides how a uri is stored:
///        - `addTokenUris` (same as 4.1.2) takes any token ids and stores a one-slot ref per token. The token at
///          position i gets the uri baseUri/i.
///        - `addUriToRange` and `addTokenUrisToRange` take a range of token ids and store one range entry, so their
///          cost doesn't grow with the number of tokens. Every token gets the same uri, or baseUri/i, respectively.
///          Pinning has to scan the range entries, so they are capped at MAX_URI_RANGES.
///      Refs record how many ranges existed when they were added, which is what orders the merge with ranges.
///      Everything is append-only, so a uri's index never changes. Pins store a stable reference (ref index or
///      range id) rather than a merged position.
///      Any uri can be updated for one token (`updateTokenUri`, stored in updatedUris on top of the stored uri).
///      An added uri can also be updated for every token of its add call (`updateSharedUri`, edits the stored uri).
/// @author mpeyfuss
/// @custom:version 4.2.0
contract ERC7160TL is
    ERC721Upgradeable,
    ERC2981TLUpgradeable,
    OwnableAccessControlUpgradeable,
    ICreatorBase,
    ICreatorToken,
    IERC721TL,
    IERC721TLSupply,
    IERC7160TL,
    IStory,
    IERC4906,
    IERC7160
{
    /////////////////////////////////////////////////////////////////////
    // Custom Types
    /////////////////////////////////////////////////////////////////////

    /// @dev Struct defining a batch mint
    struct BatchMint {
        address creator;
        uint256 fromTokenId;
        uint256 toTokenId;
        string baseUri;
    }

    /// @dev Struct for a token's own reference to a folder uri (addTokenUris)
    /// @dev Packs into a single slot
    struct TokenUriRef {
        uint64 baseUriIndex; // index into _baseUris
        uint64 folderIndex;
        uint64 rangeCount; // number of ranges when the ref was added (orders the merge with ranges)
    }

    /// @dev Struct for holding per-token ERC-7160 data
    /// @dev pinned, pinnedRange and pinRef pack into a single slot
    struct MultiMetadata {
        bool pinned;
        bool pinnedRange; // true: pinRef is a range id, false: pinRef is a ref index (0 = mint uri, i = refs[i - 1])
        uint32 pinRef;
        TokenUriRef[] refs;
        mapping(uint256 => string) updatedUris; // entry key => this token's own version of an added uri
    }

    /// @dev String representation of uint256
    using Strings for uint256;

    /// @dev String representation for address
    using Strings for address;

    /////////////////////////////////////////////////////////////////////
    // State Variables
    /////////////////////////////////////////////////////////////////////

    string public constant VERSION = "4.2.0";
    uint256 public constant MAX_TOKEN_URIS = 1000; // max refs per token
    uint256 public constant MAX_URI_RANGES = 365; // max range entries for the contract, limits the scan in pinTokenURI
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant APPROVED_MINT_CONTRACT = keccak256("APPROVED_MINT_CONTRACT");
    uint256 private _counter; // token ids
    uint256 private _burnCounter; // total burned token count
    bool public storyEnabled;
    bool public floatWhenUnpinned;
    bool public supplyLocked;
    ITLNftDelegationRegistry public tlNftDelegationRegistry;
    address private _transferValidator;
    mapping(uint256 => bool) private _burned; // flag to see if a token is burned or not -- needed for burning batch mints
    mapping(uint256 => string) private _tokenUris;
    mapping(uint256 => MultiMetadata) private _multiMetadatas;
    BatchMint[] private _batchMints; // dynamic array for batch mints
    string[] private _baseUris; // folder uris from addTokenUris
    UriRange[] private _uriRanges; // append-only range entries (addUriToRange and addTokenUrisToRange)

    /////////////////////////////////////////////////////////////////////
    // Custom Errors
    /////////////////////////////////////////////////////////////////////

    /// @dev Token uri is an empty string
    error EmptyTokenURI();

    /// @dev Token already has MAX_TOKEN_URIS refs
    error TooManyTokenURIs();

    /// @dev Contract already has MAX_URI_RANGES ranges
    error TooManyURIRanges();

    /// @dev Mint to zero address
    error MintToZeroAddress();

    /// @dev Batch size too small
    error BatchSizeTooSmall();

    /// @dev Airdrop to too few addresses
    error AirdropTooFewAddresses();

    /// @dev Caller is not approved or owner
    error CallerNotApprovedOrOwner();

    /// @dev Token does not exist
    error TokenDoesntExist();

    /// @dev Index given for ERC-7160 is invalid
    error InvalidTokenURIIndex();

    /// @dev No tokens in tokenIds array
    error NoTokensSpecified();

    /// @dev Not owner, admin, or mint contract
    error NotOwnerAdminOrMintContract();

    /// @dev Caller is not the owner or delegate of the owner of the specific token
    error CallerNotTokenOwnerOrDelegate();

    /// @dev Story not enabled for collectors
    error StoryNotEnabled();

    /// @dev Supply locked
    error SupplyIsLocked();

    /// @dev Transfer validator disabled
    error TransferValidatorDisabled();

    /////////////////////////////////////////////////////////////////////
    // Constructor
    /////////////////////////////////////////////////////////////////////

    /// @param disable Boolean to disable initialization for the implementation contract
    constructor(bool disable) {
        if (disable) _disableInitializers();
    }

    /////////////////////////////////////////////////////////////////////
    // Initializer
    /////////////////////////////////////////////////////////////////////

    /// @param name The name of the 721 contract
    /// @param symbol The symbol of the 721 contract
    /// @param defaultRoyaltyRecipient The default address for royalty payments
    /// @param defaultRoyaltyPercentage The default royalty percentage in basis points, capped at MAX_ROYALTY
    /// @param initOwner The owner of the contract
    /// @param admins Array of admin addresses to add to the contract
    /// @param enableStory A bool deciding whether to add story fuctionality or not
    /// @param initTransferValidator Address of the transfer validators to use
    /// @param initListId The initial list id to use in the transfer validator (allows Transient protocol)
    /// @param initNftDelegationRegistry Address of the TL nft delegation registry to use
    function initialize(
        string memory name,
        string memory symbol,
        address defaultRoyaltyRecipient,
        uint256 defaultRoyaltyPercentage,
        address initOwner,
        address[] memory admins,
        bool enableStory,
        address initTransferValidator,
        uint48 initListId,
        address initNftDelegationRegistry
    ) external initializer {
        // initialize parent contracts
        __ERC721_init(name, symbol);
        __EIP2981TL_init(defaultRoyaltyRecipient, defaultRoyaltyPercentage);
        __OwnableAccessControl_init(initOwner);

        // add admins
        _setRole(ADMIN_ROLE, admins, true);

        // story
        storyEnabled = enableStory;
        emit StoryStatusUpdate(initOwner, enableStory);

        // transfer validator
        _transferValidator = initTransferValidator;
        emit TransferValidatorUpdated(address(0), initTransferValidator);
        _setupTransferValidatorV5(initTransferValidator, initListId);

        // nft delegation registry
        tlNftDelegationRegistry = ITLNftDelegationRegistry(initNftDelegationRegistry);
        emit NftDelegationRegistryUpdate(initOwner, address(0), initNftDelegationRegistry);
    }

    /////////////////////////////////////////////////////////////////////
    // General Functions
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc ICreatorBase
    function totalSupply() external view override(ICreatorBase, IERC721TLSupply) returns (uint256) {
        return _counter - _burnCounter;
    }

    /// @notice Function to get the total number of tokens ever minted (including burned tokens)
    /// @dev Token ids are sequential, so this is also the highest token id minted
    function totalMinted() external view returns (uint256) {
        return _counter;
    }

    /// @notice Function to get the total number of tokens burned
    function totalBurned() external view returns (uint256) {
        return _burnCounter;
    }

    /////////////////////////////////////////////////////////////////////
    // Access Control Functions
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc ICreatorBase
    function setApprovedMintContracts(address[] calldata minters, bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
        _setRole(APPROVED_MINT_CONTRACT, minters, status);
    }

    /////////////////////////////////////////////////////////////////////
    // Mint Functions
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IERC721TL
    function mint(address recipient, string calldata uri) external onlyRoleOrOwner(ADMIN_ROLE) {
        _mintSingle(recipient, uri, false, address(0), 0);
    }

    /// @inheritdoc IERC721TL
    function mint(address recipient, string calldata uri, address royaltyAddress, uint256 royaltyPercent)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        _mintSingle(recipient, uri, true, royaltyAddress, royaltyPercent);
    }

    /// @inheritdoc IERC721TL
    function batchMint(address recipient, uint128 numTokens, string calldata baseUri)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        if (supplyLocked) revert SupplyIsLocked();
        if (recipient == address(0)) revert MintToZeroAddress();
        if (bytes(baseUri).length == 0) revert EmptyTokenURI();
        if (numTokens < 2) revert BatchSizeTooSmall();
        uint256 start = _counter + 1;
        uint256 end = start + numTokens - 1;
        unchecked {
            _counter += numTokens;
        }
        _batchMints.push(BatchMint(recipient, start, end, baseUri));

        _increaseBalance(recipient, numTokens); // this function adds the number of tokens to the recipient address

        for (uint256 id = start; id < end + 1; ++id) {
            emit Transfer(address(0), recipient, id);
        }
    }

    /// @inheritdoc IERC721TL
    function airdrop(address[] calldata addresses, string calldata baseUri) external onlyRoleOrOwner(ADMIN_ROLE) {
        if (supplyLocked) revert SupplyIsLocked();
        if (bytes(baseUri).length == 0) revert EmptyTokenURI();
        if (addresses.length < 2) revert AirdropTooFewAddresses();

        uint256 start = _counter + 1;
        uint256 end = start + addresses.length - 1;
        unchecked {
            _counter += addresses.length;
        }
        _batchMints.push(BatchMint(address(0), start, end, baseUri));
        for (uint256 i = 0; i < addresses.length; i++) {
            _mint(addresses[i], start + i);
        }
    }

    /// @inheritdoc IERC721TL
    function externalMint(address recipient, string calldata uri) external onlyRole(APPROVED_MINT_CONTRACT) {
        _mintSingle(recipient, uri, false, address(0), 0);
    }

    /////////////////////////////////////////////////////////////////////
    // Burn Functions
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IERC721TL
    function burn(uint256 tokenId) external {
        address owner = ownerOf(tokenId);
        if (!_isAuthorized(owner, msg.sender, tokenId)) revert CallerNotApprovedOrOwner();
        _burnWithTracking(tokenId);
    }

    /// @notice Internal helper function to burn with tracking
    function _burnWithTracking(uint256 tokenId) internal {
        _burn(tokenId);
        _burned[tokenId] = true;
        unchecked {
            _burnCounter++;
        }
    }

    /////////////////////////////////////////////////////////////////////
    // Lock Functions
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IERC721TL
    function lockSupply() external onlyRoleOrOwner(ADMIN_ROLE) {
        if (supplyLocked) revert SupplyIsLocked();
        supplyLocked = true;

        emit IERC721TL.SupplyLocked(msg.sender);
    }

    /////////////////////////////////////////////////////////////////////
    // Royalty Functions
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc ICreatorBase
    function setDefaultRoyalty(address newRecipient, uint256 newPercentage) external onlyRoleOrOwner(ADMIN_ROLE) {
        _setDefaultRoyaltyInfo(newRecipient, newPercentage);
    }

    /// @inheritdoc ICreatorBase
    function setTokenRoyalty(uint256 tokenId, address newRecipient, uint256 newPercentage)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        _overrideTokenRoyaltyInfo(tokenId, newRecipient, newPercentage);
    }

    /////////////////////////////////////////////////////////////////////
    // ERC-7160 Functions
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IERC7160TL
    function setUnpinnedFloatState(bool float) external onlyRoleOrOwner(ADMIN_ROLE) {
        floatWhenUnpinned = float;
        if (_counter > 0) emit BatchMetadataUpdate(1, _counter);
    }

    /// @inheritdoc IERC7160TL
    function addTokenUris(uint256[] calldata tokenIds, string calldata baseUri) external {
        _checkMetadataAdder();
        if (bytes(baseUri).length == 0) revert EmptyTokenURI();
        if (tokenIds.length == 0) revert NoTokensSpecified();
        uint64 baseUriIndex = uint64(_baseUris.length);
        uint64 rangeCount = uint64(_uriRanges.length);
        _baseUris.push(baseUri);
        for (uint256 i = 0; i < tokenIds.length; ++i) {
            _requireExists(tokenIds[i]);
            TokenUriRef[] storage refs = _multiMetadatas[tokenIds[i]].refs;
            if (refs.length >= MAX_TOKEN_URIS) revert TooManyTokenURIs();
            refs.push(TokenUriRef(baseUriIndex, uint64(i), rangeCount));
            emit MetadataUpdate(tokenIds[i]);
        }
    }

    /// @inheritdoc IERC7160TL
    function addTokenUrisToRange(uint256 fromTokenId, uint256 toTokenId, string calldata baseUri) external {
        _addRange(fromTokenId, toTokenId, baseUri, true);
    }

    /// @inheritdoc IERC7160TL
    function addUriToRange(uint256 fromTokenId, uint256 toTokenId, string calldata uri) external {
        _addRange(fromTokenId, toTokenId, uri, false);
    }

    /// @inheritdoc IERC7160TL
    function updateTokenUri(uint256 tokenId, uint256 index, string calldata newUri)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        if (bytes(newUri).length == 0) revert EmptyTokenURI();
        _requireExists(tokenId);
        (bool isRange, uint256 ref) = _resolveIndex(tokenId, index);

        // index 0: the token's mint uri, for this token only
        if (!isRange && ref == 0) {
            _tokenUris[tokenId] = newUri;
            emit MetadataUpdate(tokenId);
            return;
        }

        // added uri: this token's own version, on top of the stored uri
        _multiMetadatas[tokenId].updatedUris[_entryKey(isRange, ref)] = newUri;
        emit MetadataUpdate(tokenId);
    }

    /// @inheritdoc IERC7160TL
    function updateSharedUri(uint256 tokenId, uint256 index, string calldata newUri)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        if (bytes(newUri).length == 0) revert EmptyTokenURI();
        _requireExists(tokenId);
        if (index == 0) revert InvalidTokenURIIndex(); // mint uris aren't shared
        (bool isRange, uint256 ref) = _resolveIndex(tokenId, index);

        if (isRange) {
            UriRange storage range = _uriRanges[ref];
            range.uri = newUri;
            emit BatchMetadataUpdate(range.fromTokenId, range.toTokenId);
        } else {
            _baseUris[_multiMetadatas[tokenId].refs[ref - 1].baseUriIndex] = newUri;
            emit BatchMetadataUpdate(1, _counter); // the ids can be anywhere in the collection
        }
    }

    /// @inheritdoc IERC7160TL
    function getTokenUriInfo(uint256 tokenId, uint256 index) external view returns (TokenUriInfo memory info) {
        _requireExists(tokenId);
        if (index == 0) return info; // UriSource.Mint
        (bool isRange, uint256 ref) = _resolveIndex(tokenId, index);
        MultiMetadata storage m = _multiMetadatas[tokenId];

        info.isUpdated = bytes(m.updatedUris[_entryKey(isRange, ref)]).length != 0;
        if (isRange) {
            UriRange storage range = _uriRanges[ref];
            info.source = range.isFolder ? UriSource.FolderRange : UriSource.SharedRange;
            info.sourceId = ref;
            info.fromTokenId = range.fromTokenId;
            info.toTokenId = range.toTokenId;
        } else {
            info.source = UriSource.TokenIds;
            info.sourceId = m.refs[ref - 1].baseUriIndex;
        }
    }

    /// @inheritdoc IERC7160TL
    function getUriRanges() external view returns (UriRange[] memory) {
        return _uriRanges;
    }

    /// @inheritdoc IERC7160
    function tokenURIs(uint256 tokenId) external view returns (uint256 index, string[] memory uris, bool pinned) {
        _requireExists(tokenId);
        MultiMetadata storage m = _multiMetadatas[tokenId];

        // ranges covering this token, in the order they were added
        uint256[] memory covering = new uint256[](_uriRanges.length);
        uint256 numCovering = 0;
        for (uint256 j = 0; j < covering.length; ++j) {
            if (_inRange(j, tokenId)) covering[numCovering++] = j;
        }

        uint256 numRefs = m.refs.length;
        uris = new string[](1 + numRefs + numCovering);
        uris[0] = _getMintedMetadataUri(tokenId);
        pinned = m.pinned;
        uint256 pinKey = _entryKey(m.pinnedRange, m.pinRef);

        // merge refs and covering ranges in the order they were added
        uint256 i = 0;
        uint256 k = 0;
        for (uint256 pos = 1; pos < uris.length; ++pos) {
            uint256 key;
            if (k == numCovering || (i < numRefs && m.refs[i].rangeCount <= covering[k])) {
                uris[pos] = _getOwnUri(tokenId, ++i);
                key = _entryKey(false, i);
            } else {
                uris[pos] = _getRangeUri(covering[k], tokenId);
                key = _entryKey(true, covering[k++]);
            }
            if (pinned && key == pinKey) index = pos;
        }

        if (!pinned && floatWhenUnpinned) index = uris.length - 1;
    }

    /// @inheritdoc IERC7160
    /// @dev The index is the merged index from tokenURIs; a stable reference to the entry is stored
    function pinTokenURI(uint256 tokenId, uint256 index) external {
        _requireExists(tokenId);
        if (!_isTokenOwnerOrDelegate(tokenId)) revert CallerNotTokenOwnerOrDelegate();
        (bool isRange, uint256 ref) = _resolveIndex(tokenId, index);

        MultiMetadata storage m = _multiMetadatas[tokenId];
        m.pinned = true;
        m.pinnedRange = isRange;
        m.pinRef = uint32(ref);

        emit TokenUriPinned(tokenId, index);
        emit MetadataUpdate(tokenId);
    }

    /// @inheritdoc IERC7160
    function unpinTokenURI(uint256 tokenId) external {
        _requireExists(tokenId);
        if (!_isTokenOwnerOrDelegate(tokenId)) revert CallerNotTokenOwnerOrDelegate();

        _multiMetadatas[tokenId].pinned = false;

        emit TokenUriUnpinned(tokenId);
        emit MetadataUpdate(tokenId);
    }

    /// @inheritdoc IERC7160
    function hasPinnedTokenURI(uint256 tokenId) external view returns (bool) {
        _requireExists(tokenId);
        return _multiMetadatas[tokenId].pinned;
    }

    /// @inheritdoc ERC721Upgradeable
    function tokenURI(uint256 tokenId) public view override(ERC721Upgradeable) returns (string memory) {
        _requireExists(tokenId);
        MultiMetadata storage m = _multiMetadatas[tokenId];

        // pinned -> direct lookup
        if (m.pinned) {
            return m.pinnedRange ? _getRangeUri(m.pinRef, tokenId) : _getOwnUri(tokenId, m.pinRef);
        }

        // not floating -> mint uri
        if (!floatWhenUnpinned) return _getMintedMetadataUri(tokenId);

        // floating -> latest of (last ref, last covering range added after it)
        uint256 numRefs = m.refs.length;
        uint256 lastRefRangeCount = numRefs == 0 ? 0 : m.refs[numRefs - 1].rangeCount;
        for (uint256 j = _uriRanges.length; j > lastRefRangeCount; --j) {
            if (_inRange(j - 1, tokenId)) return _getRangeUri(j - 1, tokenId);
        }
        return _getOwnUri(tokenId, numRefs);
    }

    /////////////////////////////////////////////////////////////////////
    // Story Inscriptions
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IStory
    function addCollectionStory(
        string calldata,
        /*creatorName*/
        string calldata story
    )
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        emit CollectionStory(msg.sender, msg.sender.toHexString(), story);
    }

    /// @inheritdoc IStory
    function addCreatorStory(
        uint256 tokenId,
        string calldata,
        /*creatorName*/
        string calldata story
    )
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        _requireExists(tokenId);
        emit CreatorStory(tokenId, msg.sender, msg.sender.toHexString(), story);
    }

    /// @inheritdoc IStory
    function addStory(
        uint256 tokenId,
        string calldata,
        /*collectorName*/
        string calldata story
    )
        external
    {
        if (!storyEnabled) revert StoryNotEnabled();
        if (!_isTokenOwnerOrDelegate(tokenId)) revert CallerNotTokenOwnerOrDelegate();
        emit Story(tokenId, msg.sender, msg.sender.toHexString(), story);
    }

    /// @inheritdoc ICreatorBase
    function setStoryStatus(bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
        storyEnabled = status;
        emit StoryStatusUpdate(msg.sender, status);
    }

    /////////////////////////////////////////////////////////////////////
    // Transfer Validator
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc ICreatorToken
    function setTransferValidator(address newTransferValidator) external onlyRoleOrOwner(ADMIN_ROLE) {
        if (_transferValidator == address(0)) revert TransferValidatorDisabled();
        address oldTransferValidator = _transferValidator;
        _transferValidator = newTransferValidator;
        emit TransferValidatorUpdated(oldTransferValidator, newTransferValidator);
    }

    /// @inheritdoc ICreatorToken
    function getTransferValidationFunction() external pure returns (bytes4 functionSignature, bool isViewFunction) {
        functionSignature = bytes4(keccak256("validateTransfer(address,address,address,uint256)"));
        isViewFunction = true;
    }

    /// @inheritdoc ICreatorToken
    function getTransferValidator() external view returns (address validator) {
        validator = _transferValidator;
    }

    /// @inheritdoc ERC721Upgradeable
    function _update(address to, uint256 tokenId, address auth) internal override(ERC721Upgradeable) returns (address) {
        // only check transfer validator if not a mint or burn, transfer validator is set, and royalty > 0
        address transferValidator = _transferValidator;
        address from = _ownerOf(tokenId);
        (, uint256 royaltyPerc) = _getRoyalty(tokenId);
        if (from != address(0) && to != address(0) && transferValidator != address(0) && royaltyPerc > 0) {
            ITransferValidator(transferValidator).validateTransfer(msg.sender, from, to, tokenId);
        }

        // run the inherited update function
        return ERC721Upgradeable._update(to, tokenId, auth);
    }

    /////////////////////////////////////////////////////////////////////
    // NFT Delegation Registry
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc ICreatorBase
    function setNftDelegationRegistry(address newNftDelegationRegistry) external onlyRoleOrOwner(ADMIN_ROLE) {
        address oldNftDelegationRegistry = address(tlNftDelegationRegistry);
        tlNftDelegationRegistry = ITLNftDelegationRegistry(newNftDelegationRegistry);
        emit NftDelegationRegistryUpdate(msg.sender, oldNftDelegationRegistry, newNftDelegationRegistry);
    }

    /////////////////////////////////////////////////////////////////////
    // Withdraw Funds
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc ICreatorBase
    function withdrawERC20(address currency, uint256 amount, address recipient) external onlyRoleOrOwner(ADMIN_ROLE) {
        SafeERC20.safeTransfer(IERC20(currency), recipient, amount);
    }

    /// @inheritdoc ICreatorBase
    function withdrawERC721(address token, uint256 id, address recipient) external onlyRoleOrOwner(ADMIN_ROLE) {
        IERC721(token).safeTransferFrom(address(this), recipient, id);
    }

    /////////////////////////////////////////////////////////////////////
    // ERC-165 Support
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC721Upgradeable, ERC2981TLUpgradeable, IERC165)
        returns (bool)
    {
        return (ERC721Upgradeable.supportsInterface(interfaceId) || ERC2981TLUpgradeable.supportsInterface(interfaceId)
                || interfaceId == 0x49064906 // ERC-4906
                || interfaceId == type(IERC7160).interfaceId || interfaceId == type(ICreatorBase).interfaceId
                || interfaceId == type(ICreatorToken).interfaceId || interfaceId == type(IStory).interfaceId
                || interfaceId == 0x0d23ecb9 // previous story contract version that is still supported
                || interfaceId == type(IERC721TL).interfaceId || interfaceId == type(IERC721TLSupply).interfaceId
                || interfaceId == type(IERC7160TL).interfaceId);
    }

    /////////////////////////////////////////////////////////////////////
    // Internal Functions
    /////////////////////////////////////////////////////////////////////

    /// @notice Function to find the batch mint containing a token id (#70)
    /// @dev Batch mints are pushed with increasing, non-overlapping token id ranges, so the array is sorted
    ///      and can be binary searched. Uses a storage pointer so the base uri string is never loaded.
    /// @param tokenId The token id to look up
    /// @return found Whether the token id is in a batch mint
    /// @return index The index of the batch mint in the batch mints array
    function _findBatchMint(uint256 tokenId) internal view returns (bool found, uint256 index) {
        uint256 low = 0;
        uint256 high = _batchMints.length;
        while (low < high) {
            uint256 mid = (low + high) / 2;
            BatchMint storage batch = _batchMints[mid];
            if (tokenId < batch.fromTokenId) {
                high = mid;
            } else if (tokenId > batch.toTokenId) {
                low = mid + 1;
            } else {
                return (true, mid);
            }
        }
    }

    /// @notice Function to get the uri for a token in a batch mint
    /// @param tokenId The token id to look up
    /// @return uri The uri, or an empty string if the token isn't in a batch mint
    function _getBatchUri(uint256 tokenId) internal view returns (string memory uri) {
        (bool found, uint256 i) = _findBatchMint(tokenId);
        if (found) {
            BatchMint storage batch = _batchMints[i];
            uri = _folderUri(batch.baseUri, tokenId - batch.fromTokenId);
        }
    }

    /// @notice Function to get the creator (initial owner) of a token in a batch mint
    /// @dev Does not load the base uri string
    /// @param tokenId The token id to look up
    /// @return The batch mint creator, or the zero address if the token isn't in a batch mint
    function _getBatchOwner(uint256 tokenId) internal view returns (address) {
        (bool found, uint256 i) = _findBatchMint(tokenId);
        return found ? _batchMints[i].creator : address(0);
    }

    /// @notice Function to override { ERC721Upgradeable._ownerOf } to allow for batch minting
    /// @inheritdoc ERC721Upgradeable
    function _ownerOf(uint256 tokenId) internal view override(ERC721Upgradeable) returns (address) {
        if (_burned[tokenId]) {
            return address(0);
        } else {
            if (tokenId > 0 && tokenId <= _counter) {
                address owner = ERC721Upgradeable._ownerOf(tokenId);
                if (owner == address(0)) {
                    // see if can find token in a batch mint
                    owner = _getBatchOwner(tokenId);
                }
                return owner;
            } else {
                return address(0);
            }
        }
    }

    /// @notice internal function to get original metadata uri from mint
    function _getMintedMetadataUri(uint256 tokenId) internal view returns (string memory uri) {
        uri = _tokenUris[tokenId];
        if (bytes(uri).length == 0) {
            uri = _getBatchUri(tokenId);
        }
    }

    /// @notice internal function to mint a single token with its own uri
    /// @dev The royalty override (if any) is stored before minting
    function _mintSingle(
        address recipient,
        string calldata uri,
        bool overrideRoyalty,
        address royaltyAddress,
        uint256 royaltyPercent
    ) internal {
        if (supplyLocked) revert SupplyIsLocked();
        if (bytes(uri).length == 0) revert EmptyTokenURI();
        uint256 tokenId;
        unchecked {
            tokenId = ++_counter;
        }
        _tokenUris[tokenId] = uri;
        if (overrideRoyalty) _overrideTokenRoyaltyInfo(tokenId, royaltyAddress, royaltyPercent);
        _mint(recipient, tokenId);
    }

    /// @notice internal function to revert if a token doesn't exist
    function _requireExists(uint256 tokenId) internal view {
        if (!_exists(tokenId)) revert TokenDoesntExist();
    }

    /// @notice internal function to add a uri to a range of token ids
    /// @dev Ids only have to have been minted, so a burned token doesn't split a range
    function _addRange(uint256 fromTokenId, uint256 toTokenId, string calldata uri, bool isFolder) internal {
        _checkMetadataAdder();
        if (bytes(uri).length == 0) revert EmptyTokenURI();
        if (fromTokenId > toTokenId) revert NoTokensSpecified();
        if (fromTokenId == 0 || toTokenId > _counter) revert TokenDoesntExist();
        if (_uriRanges.length >= MAX_URI_RANGES) revert TooManyURIRanges();
        _uriRanges.push(UriRange(uint120(fromTokenId), uint120(toTokenId), isFolder, uri));
        emit BatchMetadataUpdate(fromTokenId, toTokenId);
    }

    /// @notice internal function to check if a range entry covers a token
    function _inRange(uint256 rangeId, uint256 tokenId) internal view returns (bool) {
        UriRange storage range = _uriRanges[rangeId];
        return tokenId >= range.fromTokenId && tokenId <= range.toTokenId;
    }

    /// @notice internal function to get a range entry's uri for a token
    function _getRangeUri(uint256 rangeId, uint256 tokenId) internal view returns (string memory uri) {
        uri = _multiMetadatas[tokenId].updatedUris[_entryKey(true, rangeId)];
        if (bytes(uri).length != 0) return uri;
        UriRange storage range = _uriRanges[rangeId];
        uri = range.uri;
        if (range.isFolder) uri = _folderUri(uri, tokenId - range.fromTokenId);
    }

    /// @notice internal function to get a token's own uri by reference (0 = mint uri, i = refs[i - 1])
    function _getOwnUri(uint256 tokenId, uint256 ref) internal view returns (string memory uri) {
        if (ref == 0) return _getMintedMetadataUri(tokenId);
        uri = _multiMetadatas[tokenId].updatedUris[_entryKey(false, ref)];
        if (bytes(uri).length != 0) return uri;
        TokenUriRef storage tokenRef = _multiMetadatas[tokenId].refs[ref - 1];
        return _folderUri(_baseUris[tokenRef.baseUriIndex], tokenRef.folderIndex);
    }

    /// @notice internal function to build baseUri/index
    function _folderUri(string memory baseUri, uint256 index) internal pure returns (string memory) {
        return string(abi.encodePacked(baseUri, "/", index.toString()));
    }

    /// @notice internal function to build a unique key for one of a token's entries, from its stable reference
    function _entryKey(bool isRange, uint256 ref) internal pure returns (uint256) {
        return isRange ? ref | (1 << 255) : ref;
    }

    /// @notice internal function to resolve a merged index (as returned by tokenURIs) to a stable reference
    /// @dev Reverts with InvalidTokenURIIndex if the index is out of range
    /// @return isRange Whether the index points to a range entry
    /// @return ref Range id if isRange, otherwise ref index (0 = mint uri, i = refs[i - 1])
    function _resolveIndex(uint256 tokenId, uint256 index) internal view returns (bool isRange, uint256 ref) {
        if (index == 0) return (false, 0);
        TokenUriRef[] storage refs = _multiMetadatas[tokenId].refs;
        uint256 numRefs = refs.length;
        uint256 numRanges = _uriRanges.length;

        // start from the ref that would be at `index` with no ranges, and step back one for each covering range that
        // comes before it. Ranges added after that ref can't come before it, so they aren't checked
        ref = index;
        uint256 stop = ref <= numRefs ? refs[ref - 1].rangeCount : numRanges;
        for (uint256 j = 0; j < stop; ++j) {
            if (!_inRange(j, tokenId)) continue;
            // range j is at `index` if every ref before the candidate was added before it
            if (ref == 1 || (ref - 1 <= numRefs && refs[ref - 2].rangeCount <= j)) return (true, j);
            --ref;
            stop = ref <= numRefs ? refs[ref - 1].rangeCount : numRanges;
        }
        if (ref > numRefs) revert InvalidTokenURIIndex();
        return (false, ref);
    }

    /// @notice internal function to check that msg.sender can add metadata
    function _checkMetadataAdder() internal view {
        if (msg.sender != owner() && !hasRole(ADMIN_ROLE, msg.sender) && !hasRole(APPROVED_MINT_CONTRACT, msg.sender)) {
            revert NotOwnerAdminOrMintContract();
        }
    }

    /// @notice Function to check if a token exists
    /// @param tokenId The token id to check
    function _exists(uint256 tokenId) internal view returns (bool) {
        return _ownerOf(tokenId) != address(0);
    }

    /// @notice Function to get if msg.sender is the token owner or delegated owner
    function _isTokenOwnerOrDelegate(uint256 tokenId) internal view returns (bool) {
        address tokenOwner = _ownerOf(tokenId);
        if (msg.sender == tokenOwner) {
            return true;
        } else if (address(tlNftDelegationRegistry) == address(0)) {
            return false;
        } else {
            return tlNftDelegationRegistry.checkDelegateForERC721(msg.sender, tokenOwner, address(this), tokenId);
        }
    }

    /// @notice Function to setup the v5 transfer validator by Limit Break
    /// @dev We know how the rulset options work by default so all good to fix the values in code here.
    ///      But we will pass in the initial list id as that is different across chains.
    function _setupTransferValidatorV5(address transferValidator, uint48 listId) private {
        if (transferValidator == address(0)) return;

        ITransferValidator tv = ITransferValidator(transferValidator);
        tv.applyListToCollection(address(this), listId);
        tv.setRulesetOfCollection(address(this), 0, address(0), 0, 6);
    }
}
