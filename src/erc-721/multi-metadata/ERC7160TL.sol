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
import {ISharedMetadata} from "./ISharedMetadata.sol";

/// @title ERC7160TL.sol
/// @notice Sovereign ERC-7160 Creator Contract with Story Inscriptions
/// @dev A token's uri list (as returned by tokenURIs) is its mint uri at index 0, then every uri added to the token, in
///      the order they were added. Uris can be updated but never removed or reordered, so an index always points to the
///      same entry, and a pin is just an index.
/// @dev Batch mints, airdrops and additions each get a distinct folder. Per-entry overrides take
///      precedence over all later folder changes. Single-mint URIs are edited in place.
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
    ISharedMetadata,
    IStory,
    IERC4906,
    IERC7160
{
    /////////////////////////////////////////////////////////////////////
    // Custom Types
    /////////////////////////////////////////////////////////////////////

    /// @dev Struct defining a batch mint
    struct BatchMint {
        address recipient;
        uint96 baseUriIndex;
        uint256 fromTokenId;
        uint256 toTokenId;
    }

    /// @dev Struct for a uri that was added to a token
    /// @dev Packs into a single slot
    struct AddedUri {
        uint96 baseUriIndex;
        uint128 file;
        bool hasOverride; // skip the mapping lookup for unmodified entries
    }

    /// @dev Struct for holding per-token ERC-7160 data
    /// @dev The pin flag and index share a slot.
    struct MultiMetadata {
        bool pinned;
        uint248 pinnedIndex; // index in tokenURIs
        AddedUri[] addedUris; // index i in tokenURIs is addedUris[i - 1], since index 0 is the mint uri
        mapping(uint256 index => string uri) uriOverrides; // added entries only, starting at index 1
    }

    /// @dev String representation of uint256
    using Strings for uint256;

    /// @dev String representation for address
    using Strings for address;

    /////////////////////////////////////////////////////////////////////
    // State Variables
    /////////////////////////////////////////////////////////////////////

    string public constant VERSION = "4.2.0";
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant APPROVED_MINT_CONTRACT = keccak256("APPROVED_MINT_CONTRACT");
    /// @notice Maximum number of URIs per token in addition to its mint URI.
    uint256 public constant MAX_ADDITIONAL_URIS = 512;
    uint256 private _counter; // token ids
    uint256 private _burnCounter; // total burned token count
    bool public storyEnabled;
    bool public floatWhenUnpinned;
    bool public supplyLocked;
    ITLNftDelegationRegistry public tlNftDelegationRegistry;
    address private _transferValidator;
    mapping(uint256 => bool) private _burned; // flag to see if a token is burned or not -- needed for burning batch mints
    mapping(uint256 => string) private _tokenUris; // single-mint URIs and overrides for batch mints and airdrops
    mapping(uint256 => MultiMetadata) private _multiMetadatas;
    BatchMint[] private _batchMints; // dynamic array for batch mints
    string[] private _baseUris;

    /////////////////////////////////////////////////////////////////////
    // Custom Errors
    /////////////////////////////////////////////////////////////////////

    /// @dev Token uri is an empty string
    error EmptyTokenURI();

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

    /// @dev No folder exists at the specified index
    error InvalidBaseUriIndex();

    /// @dev No tokens in tokenIds array
    error NoTokensSpecified();

    /// @dev Adding another URI would exceed the limit for this token
    error MaxAdditionalUrisReached(uint256 tokenId);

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
        _requireNonEmptyUri(baseUri);
        if (numTokens < 2) revert BatchSizeTooSmall();
        uint256 start = _counter + 1;
        uint256 end = start + numTokens - 1;
        unchecked {
            _counter += numTokens;
        }
        _batchMints.push(BatchMint(recipient, _addBaseUri(baseUri), start, end));

        _increaseBalance(recipient, numTokens); // this function adds the number of tokens to the recipient address

        for (uint256 id = start; id < end + 1; ++id) {
            emit Transfer(address(0), recipient, id);
        }
    }

    /// @inheritdoc IERC721TL
    function airdrop(address[] calldata addresses, string calldata baseUri) external onlyRoleOrOwner(ADMIN_ROLE) {
        if (supplyLocked) revert SupplyIsLocked();
        _requireNonEmptyUri(baseUri);
        if (addresses.length < 2) revert AirdropTooFewAddresses();

        uint256 start = _counter + 1;
        uint256 end = start + addresses.length - 1;
        unchecked {
            _counter += addresses.length;
        }
        _batchMints.push(BatchMint(address(0), _addBaseUri(baseUri), start, end));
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
        _requireNonEmptyUri(baseUri);
        if (tokenIds.length == 0) revert NoTokensSpecified();
        uint96 baseUriIndex = _addBaseUri(baseUri);
        for (uint256 i = 0; i < tokenIds.length; ++i) {
            uint256 tokenId = tokenIds[i];
            _requireExists(tokenId);
            AddedUri[] storage addedUris = _multiMetadatas[tokenId].addedUris;
            if (addedUris.length >= MAX_ADDITIONAL_URIS) revert MaxAdditionalUrisReached(tokenId);
            addedUris.push(AddedUri(baseUriIndex, uint128(i), false));
            emit MetadataUpdate(tokenId);
        }
    }

    /// @inheritdoc IERC7160TL
    function updateTokenUri(uint256 tokenId, uint256 index, string calldata newUri)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        _requireExists(tokenId);
        _requireValidIndex(tokenId, index);
        _requireNonEmptyUri(newUri);
        if (index == 0) {
            _tokenUris[tokenId] = newUri;
        } else {
            MultiMetadata storage m = _multiMetadatas[tokenId];
            m.addedUris[index - 1].hasOverride = true;
            m.uriOverrides[index] = newUri;
        }
        emit MetadataUpdate(tokenId);
    }

    /// @inheritdoc ISharedMetadata
    function updateBaseUri(uint256 baseUriIndex, string calldata newBaseUri) external onlyRoleOrOwner(ADMIN_ROLE) {
        if (baseUriIndex >= _baseUris.length) revert InvalidBaseUriIndex();
        _requireNonEmptyUri(newBaseUri);
        _baseUris[baseUriIndex] = newBaseUri;
        emit BaseUriUpdated(baseUriIndex, newBaseUri);
        // A folder can cover arbitrary token IDs. Refresh the full minted range without enumerating them.
        emit BatchMetadataUpdate(1, _counter);
    }

    /// @inheritdoc IERC7160
    function tokenURIs(uint256 tokenId) external view returns (uint256 index, string[] memory uris, bool pinned) {
        _requireExists(tokenId);
        uris = new string[](_multiMetadatas[tokenId].addedUris.length + 1);
        for (uint256 i = 0; i < uris.length; ++i) {
            uris[i] = _getUri(tokenId, i);
        }
        index = _getDisplayedIndex(tokenId);
        pinned = _multiMetadatas[tokenId].pinned;
    }

    /// @inheritdoc IERC7160
    function pinTokenURI(uint256 tokenId, uint256 index) external {
        _requireExists(tokenId);
        if (!_isTokenOwnerOrDelegate(tokenId)) revert CallerNotTokenOwnerOrDelegate();
        _requireValidIndex(tokenId, index);

        MultiMetadata storage m = _multiMetadatas[tokenId];
        m.pinned = true;
        m.pinnedIndex = uint248(index);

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
        return _getUri(tokenId, _getDisplayedIndex(tokenId));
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
                || interfaceId == type(IERC7160TL).interfaceId || interfaceId == type(ISharedMetadata).interfaceId);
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
            uri = _folderUri(_baseUris[batch.baseUriIndex], tokenId - batch.fromTokenId);
        }
    }

    /// @notice Returns the original recipient of a batch mint
    /// @dev Does not load the base uri string
    /// @param tokenId The token id to look up
    /// @return The batch recipient, or the zero address for airdrops and tokens outside a batch
    function _getBatchOwner(uint256 tokenId) internal view returns (address) {
        (bool found, uint256 i) = _findBatchMint(tokenId);
        return found ? _batchMints[i].recipient : address(0);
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

    /// @dev Resolve index 0 from the stored URI first, then the current batch or airdrop folder.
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
        _requireNonEmptyUri(uri);
        uint256 tokenId;
        unchecked {
            tokenId = ++_counter;
        }
        _tokenUris[tokenId] = uri;
        if (overrideRoyalty) _overrideTokenRoyaltyInfo(tokenId, royaltyAddress, royaltyPercent);
        _mint(recipient, tokenId);
    }

    function _requireNonEmptyUri(string calldata uri) internal pure {
        if (bytes(uri).length == 0) revert EmptyTokenURI();
    }

    /// @notice internal function to revert if a token doesn't exist
    function _requireExists(uint256 tokenId) internal view {
        if (!_exists(tokenId)) revert TokenDoesntExist();
    }

    /// @notice internal function to revert if a token doesn't have a uri at an index of tokenURIs
    function _requireValidIndex(uint256 tokenId, uint256 index) internal view {
        if (index != 0 && index > _multiMetadatas[tokenId].addedUris.length) revert InvalidTokenURIIndex();
    }

    /// @dev Every call gets a distinct folder index, even when the URI matches a previous folder.
    function _addBaseUri(string calldata baseUri) internal returns (uint96 index) {
        if (_baseUris.length > type(uint96).max) revert InvalidBaseUriIndex();
        index = uint96(_baseUris.length);
        _baseUris.push(baseUri);
        emit BaseUriAdded(index, baseUri);
    }

    /// @notice internal function to get the index of the uri that `tokenURI` returns
    function _getDisplayedIndex(uint256 tokenId) internal view returns (uint256) {
        MultiMetadata storage m = _multiMetadatas[tokenId];
        if (m.pinned) return m.pinnedIndex;
        return floatWhenUnpinned ? m.addedUris.length : 0;
    }

    /// @notice internal function to get a token's uri at an index of tokenURIs
    function _getUri(uint256 tokenId, uint256 index) internal view returns (string memory) {
        if (index == 0) return _getMintedMetadataUri(tokenId);
        MultiMetadata storage m = _multiMetadatas[tokenId];
        AddedUri storage entry = m.addedUris[index - 1];
        if (entry.hasOverride) return m.uriOverrides[index];
        return _folderUri(_baseUris[entry.baseUriIndex], entry.file);
    }

    /// @notice internal function to build baseUri/index
    function _folderUri(string memory baseUri, uint256 index) internal pure returns (string memory) {
        return string(abi.encodePacked(baseUri, "/", index.toString()));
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
