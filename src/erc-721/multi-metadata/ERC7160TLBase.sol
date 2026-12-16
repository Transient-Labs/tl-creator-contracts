// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC4906} from "@openzeppelin-contracts-5.6.1/interfaces/IERC4906.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {IERC20} from "@openzeppelin-contracts-5.6.1/token/ERC20/IERC20.sol";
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

/// @title ERC7160TLBase.sol
/// @notice Sovereign ERC-7160 Creator Contract with Story Inscriptions, supporting both per-token
///         multi-metadata (ERC7160TL) and shared edition metadata (ERC7160TLEditions)
/// @dev The metadata mode is an immutable set by the deployable wrapper contracts
///      (ERC7160TL -> per-token mode, ERC7160TLEditions -> editions mode). Since creator contracts are
///      ERC-1167 clones, the clone reads the mode from the implementation bytecode, so the initializer
///      and all existing function selectors stay identical to v4.1.x.
///
///      Per-token mode: every token has its own uri at mint (index 0) and additional uris can be added to
///      specific tokens with addTokenUris(uint256[],string).
///      Editions mode: every token shares one list of uris, appended with addTokenUris(string[]).
///      Uri arguments passed to mint functions are ignored in editions mode.
/// @author mpeyfuss
/// @custom:version 4.2.0
abstract contract ERC7160TLBase is
    ERC721Upgradeable,
    ERC2981TLUpgradeable,
    OwnableAccessControlUpgradeable,
    ICreatorBase,
    ICreatorToken,
    IERC721TL,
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

    /// @dev Struct for specifying base uri index and folder index
    /// @dev If folderIndex == FULL_URI, the entry at baseUriIndex is a full uri (set via updateTokenUri)
    ///      and is returned as-is instead of "baseUri/folderIndex"
    struct MetadataLoc {
        uint128 baseUriIndex;
        uint128 folderIndex;
    }

    /// @dev Struct for holding additional metadata used in ERC-7160
    struct MultiMetadata {
        bool pinned;
        uint256 index;
        MetadataLoc[] metadataLocs;
    }

    /// @dev String representation of uint256
    using Strings for uint256;

    /// @dev String representation for address
    using Strings for address;

    /////////////////////////////////////////////////////////////////////
    // State Variables
    /////////////////////////////////////////////////////////////////////

    string public constant VERSION = "4.2.0";
    uint128 private constant FULL_URI = type(uint128).max; // folder index sentinel for full (updated) uris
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
    string[] private _multiMetadataBaseUris;
    BatchMint[] private _batchMints; // dynamic array for batch mints
    string[] private _editionUris; // shared token uris (editions mode only)
    bool private immutable _EDITIONS; // metadata mode, set in the implementation bytecode

    /////////////////////////////////////////////////////////////////////
    // Custom Errors
    /////////////////////////////////////////////////////////////////////

    /// @dev Token uri is an empty string
    error EmptyTokenURI();

    /// @dev No token uris set yet / provided (editions mode)
    error EmptyTokenURIs();

    /// @dev Function is not available in this contract's metadata mode
    error MetadataModeMismatch();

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
    constructor(bool disable, bool editions) {
        _EDITIONS = editions;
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
    function totalSupply() external view returns (uint256) {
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
    /// @dev In editions mode the uri is ignored
    function mint(address recipient, string calldata uri) external onlyRoleOrOwner(ADMIN_ROLE) {
        if (supplyLocked) revert SupplyIsLocked();
        _checkMintUri(uri);
        unchecked {
            _counter++;
        }
        if (!_EDITIONS) _tokenUris[_counter] = uri;
        _mint(recipient, _counter);
    }

    /// @inheritdoc IERC721TL
    /// @dev In editions mode the uri is ignored
    function mint(address recipient, string calldata uri, address royaltyAddress, uint256 royaltyPercent)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        if (supplyLocked) revert SupplyIsLocked();
        _checkMintUri(uri);
        unchecked {
            _counter++;
        }
        if (!_EDITIONS) _tokenUris[_counter] = uri;
        _overrideTokenRoyaltyInfo(_counter, royaltyAddress, royaltyPercent);
        _mint(recipient, _counter);
    }

    /// @inheritdoc IERC721TL
    /// @dev In editions mode the base uri is ignored
    function batchMint(address recipient, uint128 numTokens, string calldata baseUri)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        if (supplyLocked) revert SupplyIsLocked();
        if (recipient == address(0)) revert MintToZeroAddress();
        _checkMintUri(baseUri);
        if (numTokens < 2) revert BatchSizeTooSmall();
        uint256 start = _counter + 1;
        uint256 end = start + numTokens - 1;
        unchecked {
            _counter += numTokens;
        }
        BatchMint storage batch = _batchMints.push();
        batch.creator = recipient;
        batch.fromTokenId = start;
        batch.toTokenId = end;
        if (!_EDITIONS) batch.baseUri = baseUri;

        _increaseBalance(recipient, numTokens); // this function adds the number of tokens to the recipient address

        for (uint256 id = start; id < end + 1; ++id) {
            emit Transfer(address(0), recipient, id);
        }
    }

    /// @inheritdoc IERC721TL
    /// @dev In editions mode the base uri is ignored
    function airdrop(address[] calldata addresses, string calldata baseUri) external onlyRoleOrOwner(ADMIN_ROLE) {
        if (supplyLocked) revert SupplyIsLocked();
        _checkMintUri(baseUri);
        if (addresses.length < 2) revert AirdropTooFewAddresses();

        uint256 start = _counter + 1;
        uint256 end = start + addresses.length - 1;
        unchecked {
            _counter += addresses.length;
        }
        // airdropped tokens are minted individually, so the batch is only needed for per-token uri lookup
        if (!_EDITIONS) _batchMints.push(BatchMint(address(0), start, end, baseUri));
        for (uint256 i = 0; i < addresses.length; i++) {
            _mint(addresses[i], start + i);
        }
    }

    /// @inheritdoc IERC721TL
    /// @dev In editions mode the uri is ignored
    function externalMint(address recipient, string calldata uri) external onlyRole(APPROVED_MINT_CONTRACT) {
        if (supplyLocked) revert SupplyIsLocked();
        _checkMintUri(uri);
        unchecked {
            _counter++;
        }
        if (!_EDITIONS) _tokenUris[_counter] = uri;
        _mint(recipient, _counter);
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

    /// @notice Function to change the unpinned display state
    /// @dev floating means that the last item in the tokenUris array will be returned from `tokenUri`
    /// @dev if not floating, the first item in the tokenUris array is returned
    /// @param float Bool indicating whether to float or not
    function setUnpinnedFloatState(bool float) external onlyRoleOrOwner(ADMIN_ROLE) {
        floatWhenUnpinned = float;
        emit BatchMetadataUpdate(1, _counter);
    }

    /// @notice Function to add token uris to specific tokens (per-token mode only)
    /// @dev Written to take in many token ids and a base uri that contains metadata files with file names matching the index of each token id in the "tokenIds" array (aka folderIndex)
    /// @dev No trailing slash on the base uri
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenIds Array of token ids that get metadata added to them
    /// @param baseUri The base uri of a folder containing metadata - file names start at 0 and increase monotonically
    function addTokenUris(uint256[] calldata tokenIds, string calldata baseUri) external {
        _checkMetadataAdder();
        if (_EDITIONS) revert MetadataModeMismatch();
        if (bytes(baseUri).length == 0) revert EmptyTokenURI();
        if (tokenIds.length == 0) revert NoTokensSpecified();
        uint128 baseUriIndex = uint128(_multiMetadataBaseUris.length);
        _multiMetadataBaseUris.push(baseUri);
        for (uint256 i = 0; i < tokenIds.length; i++) {
            if (!_exists(tokenIds[i])) revert TokenDoesntExist();
            MetadataLoc memory m = MetadataLoc(baseUriIndex, uint128(i));
            _multiMetadatas[tokenIds[i]].metadataLocs.push(m);
            emit MetadataUpdate(tokenIds[i]);
        }
    }

    /// @notice Function to add token uris shared by every token (editions mode only)
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenUris Array of token uris to add
    function addTokenUris(string[] calldata tokenUris) external {
        _checkMetadataAdder();
        if (!_EDITIONS) revert MetadataModeMismatch();
        if (tokenUris.length == 0) revert EmptyTokenURIs();
        for (uint256 i = 0; i < tokenUris.length; i++) {
            _editionUris.push(tokenUris[i]);
            uint256 numTokens = _counter;
            if (numTokens > 0) {
                emit BatchMetadataUpdate(1, numTokens);
            }
        }
    }

    /// @notice Function to update a single token uri (#66)
    /// @dev Requires owner or admin. The index matches the uris array returned by tokenURIs, so pins are preserved.
    ///      Per-token mode: index 0 is the uri set at mint, later indices are uris added with addTokenUris.
    ///      Editions mode: tokenId is ignored and the shared uri at index is updated for every token.
    /// @param tokenId The token id (ignored in editions mode)
    /// @param index The index of the uri to update
    /// @param newUri The new uri (full uri, not a base uri)
    function updateTokenUri(uint256 tokenId, uint256 index, string calldata newUri)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        if (bytes(newUri).length == 0) revert EmptyTokenURI();
        if (_EDITIONS) {
            if (index >= _editionUris.length) revert InvalidTokenURIIndex();
            _editionUris[index] = newUri;
            if (_counter > 0) emit BatchMetadataUpdate(1, _counter);
        } else {
            if (!_exists(tokenId)) revert TokenDoesntExist();
            if (index >= _numTokenUris(tokenId)) revert InvalidTokenURIIndex();
            if (index == 0) {
                _tokenUris[tokenId] = newUri;
            } else {
                _multiMetadatas[tokenId].metadataLocs[index - 1] =
                    MetadataLoc(uint128(_multiMetadataBaseUris.length), FULL_URI);
                _multiMetadataBaseUris.push(newUri);
            }
            emit MetadataUpdate(tokenId);
        }
    }

    /// @notice Function to get the metadata mode
    /// @return bool True if editions mode (shared uris), false if per-token mode
    function isEditions() external view returns (bool) {
        return _EDITIONS;
    }

    /// @inheritdoc IERC7160
    function tokenURIs(uint256 tokenId) external view returns (uint256 index, string[] memory uris, bool pinned) {
        if (!_exists(tokenId)) revert TokenDoesntExist();
        MultiMetadata storage multiMetadata = _multiMetadatas[tokenId];
        // build uris
        if (_EDITIONS) {
            uris = _editionUris;
        } else {
            uint256 numLocs = multiMetadata.metadataLocs.length;
            uris = new string[](numLocs + 1);
            uris[0] = _getMintedMetadataUri(tokenId);
            for (uint256 i = 0; i < numLocs; i++) {
                uris[i + 1] = _getMultiMetadataUri(multiMetadata, i);
            }
        }
        // get if pinned
        pinned = multiMetadata.pinned;

        // set index
        if (pinned) {
            index = multiMetadata.index;
        } else {
            index = floatWhenUnpinned ? uris.length - 1 : 0;
        }
    }

    /// @inheritdoc IERC7160
    function pinTokenURI(uint256 tokenId, uint256 index) external {
        if (!_exists(tokenId)) revert TokenDoesntExist();
        if (!_isTokenOwnerOrDelegate(tokenId)) revert CallerNotTokenOwnerOrDelegate();
        if (index >= _numTokenUris(tokenId)) revert InvalidTokenURIIndex();

        _multiMetadatas[tokenId].index = index;
        _multiMetadatas[tokenId].pinned = true;

        emit TokenUriPinned(tokenId, index);
        emit MetadataUpdate(tokenId);
    }

    /// @inheritdoc IERC7160
    function unpinTokenURI(uint256 tokenId) external {
        if (!_exists(tokenId)) revert TokenDoesntExist();
        if (!_isTokenOwnerOrDelegate(tokenId)) revert CallerNotTokenOwnerOrDelegate();

        _multiMetadatas[tokenId].pinned = false;

        emit TokenUriUnpinned(tokenId);
        emit MetadataUpdate(tokenId);
    }

    /// @inheritdoc IERC7160
    function hasPinnedTokenURI(uint256 tokenId) external view returns (bool) {
        if (!_exists(tokenId)) revert TokenDoesntExist();
        return _multiMetadatas[tokenId].pinned;
    }

    /// @inheritdoc ERC721Upgradeable
    function tokenURI(uint256 tokenId) public view override(ERC721Upgradeable) returns (string memory uri) {
        if (!_exists(tokenId)) revert TokenDoesntExist();
        MultiMetadata storage multiMetadata = _multiMetadatas[tokenId];
        uint256 index;
        if (multiMetadata.pinned) {
            index = multiMetadata.index;
        } else if (floatWhenUnpinned) {
            index = _numTokenUris(tokenId) - 1;
        }
        uri = _getTokenUriAtIndex(tokenId, index);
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
        if (!_exists(tokenId)) revert TokenDoesntExist();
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
        // slither-disable-next-line unchecked-transfer
        IERC20(currency).transfer(recipient, amount);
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
                || interfaceId == type(IERC721TL).interfaceId);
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
            uri = string(abi.encodePacked(batch.baseUri, "/", (tokenId - batch.fromTokenId).toString()));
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

    /// @notice internal function to help get metadata from multi-metadata struct
    /// @param multiMetadata The multiMetadata struct in storage
    /// @param index The index of the multiMetadataLoc
    function _getMultiMetadataUri(MultiMetadata storage multiMetadata, uint256 index)
        internal
        view
        returns (string memory uri)
    {
        MetadataLoc memory loc = multiMetadata.metadataLocs[index];
        if (loc.folderIndex == FULL_URI) return _multiMetadataBaseUris[loc.baseUriIndex];
        uri = string(
            abi.encodePacked(_multiMetadataBaseUris[loc.baseUriIndex], "/", uint256(loc.folderIndex).toString())
        );
    }

    /// @notice internal function to get the number of uris a token has (as returned by tokenURIs)
    /// @param tokenId The token id
    function _numTokenUris(uint256 tokenId) internal view returns (uint256) {
        if (_EDITIONS) return _editionUris.length;
        return _multiMetadatas[tokenId].metadataLocs.length + 1;
    }

    /// @notice internal function to get the uri at a specific index of a token's uris (as returned by tokenURIs)
    /// @dev Index must be valid
    /// @param tokenId The token id
    /// @param index The index
    function _getTokenUriAtIndex(uint256 tokenId, uint256 index) internal view returns (string memory) {
        if (_EDITIONS) return _editionUris[index];
        if (index == 0) return _getMintedMetadataUri(tokenId);
        return _getMultiMetadataUri(_multiMetadatas[tokenId], index - 1);
    }

    /// @notice internal function to validate the uri passed to mint functions
    /// @dev Per-token mode requires a non-empty uri; editions mode ignores it but requires shared uris to be set
    function _checkMintUri(string calldata uri) internal view {
        if (_EDITIONS) {
            if (_editionUris.length == 0) revert EmptyTokenURIs();
        } else if (bytes(uri).length == 0) {
            revert EmptyTokenURI();
        }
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
