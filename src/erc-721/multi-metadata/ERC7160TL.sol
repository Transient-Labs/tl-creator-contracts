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
///        then the token's own entries and every shared entry that covers the token, merged in the order they were added.
///      Own entries are per-token uris. Shared entries live in one append-only log and cover ALL tokens, a RANGE of
///      token ids. A shared entry with appendId returns uri/tokenId (folder).
///      A RANGE entry written by addTokenUris(uint256[], string) has appendId == false and returns
///      uri/(tokenId - fromTokenId), i.e. the uri suffixed with the token's position in the token id array (4.1.2 naming).
///      ALL entries only cover tokens that existed when the entry was added: they store totalMinted at that time in
///      toTokenId, and cover tokenId only if tokenId <= toTokenId.
///      Own entries record the shared log length when they were added, which is what orders the merge.
///      Everything is append-only, so a uri's index never changes. Pins store a stable reference (own index or
///      shared entry id) rather than a merged position.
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

    /// @dev Struct for an entry in the shared metadata log
    /// @dev scope, appendId, fromTokenId and toTokenId pack into a single slot
    struct SharedEntry {
        uint8 scope; // SCOPE_ALL or SCOPE_RANGE
        bool appendId; // if true the uri for a token is uri/tokenId (folder); RANGE with false: uri/(tokenId - fromTokenId)
        uint112 fromTokenId; // RANGE only
        uint112 toTokenId; // RANGE: last token id covered. ALL: totalMinted when the entry was added
        string uri;
    }

    /// @dev Struct for holding per-token ERC-7160 data
    /// @dev pinned, pinnedShared and pinRef pack into a single slot; sharedLens packs 8 entries per slot
    struct MultiMetadata {
        bool pinned;
        bool pinnedShared; // true: pinRef is a shared entry id, false: pinRef is an own index (0 = mint uri)
        uint32 pinRef;
        uint32[] sharedLens; // shared log length at the time each own entry was added
        mapping(uint256 => string) uris; // own entry uris, keyed by own entry index
    }

    /// @dev String representation of uint256
    using Strings for uint256;

    /// @dev String representation for address
    using Strings for address;

    /////////////////////////////////////////////////////////////////////
    // State Variables
    /////////////////////////////////////////////////////////////////////

    string public constant VERSION = "4.2.0";
    uint256 public constant MAX_TOKEN_URIS = 1000; // max own entries per token
    uint256 public constant MAX_SHARED_URIS = 1000; // max entries in the shared log
    uint8 private constant SCOPE_ALL = 0;
    uint8 private constant SCOPE_RANGE = 1;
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
    SharedEntry[] private _sharedEntries; // append-only shared metadata log

    /////////////////////////////////////////////////////////////////////
    // Custom Errors
    /////////////////////////////////////////////////////////////////////

    /// @dev Token uri is an empty string
    error EmptyTokenURI();

    /// @dev No token uris set yet / provided (editions mode)
    error EmptyTokenURIs();

    /// @dev Token already has MAX_TOKEN_URIS own entries
    error TooManyTokenURIs();

    /// @dev Shared log already has MAX_SHARED_URIS entries
    error TooManySharedURIs();

    /// @dev Index points to a shared entry, which must be updated with updateSharedUri
    error CannotUpdateSharedURI();

    /// @dev Shared entry id does not exist
    error SharedURIDoesntExist();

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

    /// @dev No tokens have been minted yet, so a collection-wide entry would cover no tokens
    error NoTokensMinted();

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

    /// @notice Function to change the unpinned display state
    /// @dev floating means that the last item in the tokenUris array will be returned from `tokenUri`
    /// @dev if not floating, the first item in the tokenUris array is returned
    /// @param float Bool indicating whether to float or not
    function setUnpinnedFloatState(bool float) external onlyRoleOrOwner(ADMIN_ROLE) {
        floatWhenUnpinned = float;
        if (_counter > 0) emit BatchMetadataUpdate(1, _counter);
    }

    /// @notice Function to add token uris from a folder
    /// @dev The token at position i in `tokenIds` gets the uri baseUri/i (its folder index), as in 4.1.2.
    ///      One token id: appends an own entry `baseUri/0` to that token.
    ///      Consecutive ascending token ids: appends ONE shared RANGE entry (appendId == false) unless the shared log
    ///      is full, in which case it falls back to own entries `baseUri/i`, so each token resolves to
    ///      baseUri/(tokenId - first). Any other order, or repeated ids: appends an own entry `baseUri/i` to each token.
    /// @dev Single id and own-entry paths require the token to exist (burned ids revert). For consecutive ids stored as
    ///      a RANGE entry, each id only has to have been minted (0 < id <= totalMinted); burned ids don't revert.
    /// @dev No trailing slash on the base uri
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenIds Array of token ids that get metadata added to them
    /// @param baseUri The base uri of a folder of metadata; file names start at 0 and follow the order of `tokenIds`
    function addTokenUris(uint256[] calldata tokenIds, string calldata baseUri) external {
        _checkMetadataAdder();
        if (bytes(baseUri).length == 0) revert EmptyTokenURI();
        uint256 numTokens = tokenIds.length;
        if (numTokens == 0) revert NoTokensSpecified();

        // single token -> own entry baseUri/0
        if (numTokens == 1) {
            uint256 tokenId = tokenIds[0];
            _requireExists(tokenId);
            _pushOwnUri(tokenId, string(abi.encodePacked(baseUri, "/0")));
            emit MetadataUpdate(tokenId);
            return;
        }

        // consecutive ascending ids -> one shared RANGE entry resolving to baseUri/(tokenId - first)
        uint256 first = tokenIds[0];
        uint256 last = tokenIds[numTokens - 1];
        uint256 counter = _counter;
        bool isRange = true;
        for (uint256 i = 0; i < numTokens; ++i) {
            // minted-id check only (no ownership lookups): covering a burned token is harmless since it can't be read
            if (tokenIds[i] == 0 || tokenIds[i] > counter) revert TokenDoesntExist();
            if (tokenIds[i] != first + i) isRange = false;
        }
        // shared log full -> fall through to own entries; baseUri/i names the same files as the range path
        if (isRange && _sharedEntries.length < MAX_SHARED_URIS) {
            _pushSharedEntry(SCOPE_RANGE, false, baseUri, first, last);
            emit BatchMetadataUpdate(first, last);
            return;
        }

        // otherwise -> one own entry baseUri/i per position
        for (uint256 i = 0; i < numTokens; ++i) {
            uint256 tokenId = tokenIds[i];
            _requireExists(tokenId);
            _pushOwnUri(tokenId, string(abi.encodePacked(baseUri, "/", i.toString())));
            emit MetadataUpdate(tokenId);
        }
    }

    /// @notice Function to add uris shared by every token (collection-wide, e.g. editions)
    /// @dev Each uri is appended to the shared log as an ALL entry, used as-is
    /// @dev Reverts with NoTokensMinted if no tokens have been minted yet
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenUris Array of token uris to add
    function addTokenUris(string[] calldata tokenUris) external {
        _checkMetadataAdder();
        uint256 numUris = tokenUris.length;
        if (numUris == 0) revert EmptyTokenURIs();
        for (uint256 i = 0; i < numUris; ++i) {
            if (bytes(tokenUris[i]).length == 0) revert EmptyTokenURI();
        }
        // snapshot: ALL entries only cover tokens minted so far
        uint256 counter = _counter;
        if (counter == 0) revert NoTokensMinted();
        for (uint256 i = 0; i < numUris; ++i) {
            _pushSharedEntry(SCOPE_ALL, false, tokenUris[i], 0, counter);
        }
        _emitAllMetadataUpdate();
    }

    /// @notice Function to add several uris to a single token in one transaction
    /// @dev Appends each uri, as-is, as one of the token's own entries, in order. Emits a single MetadataUpdate
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenId The token id that gets the uris
    /// @param uris Array of uris to append (must be non-empty, and no uri may be empty)
    function addTokenUris(uint256 tokenId, string[] calldata uris) external {
        _checkMetadataAdder();
        uint256 numUris = uris.length;
        if (numUris == 0) revert EmptyTokenURIs();
        _requireExists(tokenId);
        MultiMetadata storage m = _multiMetadatas[tokenId];
        uint256 ownIndex = m.sharedLens.length;
        if (ownIndex + numUris > MAX_TOKEN_URIS) revert TooManyTokenURIs();
        uint32 sharedLen = uint32(_sharedEntries.length);
        for (uint256 i = 0; i < numUris; ++i) {
            string calldata uri = uris[i];
            if (bytes(uri).length == 0) revert EmptyTokenURI();
            m.sharedLens.push(sharedLen);
            m.uris[ownIndex++] = uri;
        }
        emit MetadataUpdate(tokenId);
    }

    /// @notice Function to add a folder uri for every token minted so far (each covered token resolves to baseUri/tokenId)
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @dev No trailing slash on the base uri
    /// @dev Reverts with NoTokensMinted if no tokens have been minted yet
    /// @param baseUri The folder base uri
    function addCollectionUri(string calldata baseUri) external {
        _checkMetadataAdder();
        if (bytes(baseUri).length == 0) revert EmptyTokenURI();
        if (_counter == 0) revert NoTokensMinted();
        // snapshot: only tokens minted so far are covered
        _pushSharedEntry(SCOPE_ALL, true, baseUri, 0, _counter);
        _emitAllMetadataUpdate();
    }

    /// @notice Function to update one of a token's own uris (#66)
    /// @dev Requires owner or admin. The index matches tokenURIs. Index 0 is the mint uri.
    ///      Reverts with CannotUpdateSharedURI if the index points to a shared entry (use updateSharedUri).
    /// @param tokenId The token id
    /// @param index The index of the uri to update (as returned by tokenURIs)
    /// @param newUri The new uri
    function updateTokenUri(uint256 tokenId, uint256 index, string calldata newUri)
        external
        onlyRoleOrOwner(ADMIN_ROLE)
    {
        if (bytes(newUri).length == 0) revert EmptyTokenURI();
        _requireExists(tokenId);
        (bool isShared, uint256 ref) = _resolveIndex(tokenId, index);
        if (isShared) revert CannotUpdateSharedURI();
        if (ref == 0) {
            _tokenUris[tokenId] = newUri;
        } else {
            _multiMetadatas[tokenId].uris[ref - 1] = newUri;
        }
        emit MetadataUpdate(tokenId);
    }

    /// @notice Function to update a shared entry's uri (scope and appendId are unchanged)
    /// @dev Requires owner or admin
    /// @param entryId The shared entry id (see SharedUriAdded, resolveTokenUriIndex, or getSharedEntry)
    /// @param newUri The new uri
    function updateSharedUri(uint256 entryId, string calldata newUri) external onlyRoleOrOwner(ADMIN_ROLE) {
        if (bytes(newUri).length == 0) revert EmptyTokenURI();
        if (entryId >= _sharedEntries.length) revert SharedURIDoesntExist();
        SharedEntry storage entry = _sharedEntries[entryId];
        entry.uri = newUri;
        if (entry.scope == SCOPE_RANGE) {
            emit BatchMetadataUpdate(entry.fromTokenId, entry.toTokenId);
        } else {
            // ALL: only tokens minted when the entry was added (1..toTokenId) are affected
            emit BatchMetadataUpdate(1, entry.toTokenId);
        }
    }

    /// @inheritdoc IERC7160TL
    function resolveTokenUriIndex(uint256 tokenId, uint256 index) external view returns (bool isShared, uint256 ref) {
        _requireExists(tokenId);
        return _resolveIndex(tokenId, index);
    }

    /// @inheritdoc IERC7160TL
    function getSharedEntryCount() external view returns (uint256) {
        return _sharedEntries.length;
    }

    /// @inheritdoc IERC7160TL
    function getSharedEntry(uint256 entryId)
        external
        view
        returns (uint8 scope, bool appendId, uint112 fromTokenId, uint112 toTokenId, string memory uri)
    {
        if (entryId >= _sharedEntries.length) revert SharedURIDoesntExist();
        SharedEntry storage entry = _sharedEntries[entryId];
        return (entry.scope, entry.appendId, entry.fromTokenId, entry.toTokenId, entry.uri);
    }

    /// @inheritdoc IERC7160
    function tokenURIs(uint256 tokenId) external view returns (uint256 index, string[] memory uris, bool pinned) {
        _requireExists(tokenId);
        MultiMetadata storage m = _multiMetadatas[tokenId];

        // shared entries covering this token, in log order
        uint256[] memory covering = new uint256[](_sharedEntries.length);
        uint256 numCovering = 0;
        for (uint256 j = 0; j < covering.length; ++j) {
            if (_covers(j, tokenId)) covering[numCovering++] = j;
        }

        uint256 numOwn = m.sharedLens.length;
        uris = new string[](1 + numOwn + numCovering);
        uris[0] = _getMintedMetadataUri(tokenId);
        pinned = m.pinned;
        uint256 pinKey = _pinKey(m.pinnedShared, m.pinRef);

        // merge own entries and covering shared entries chronologically
        uint256 i = 0;
        uint256 k = 0;
        for (uint256 pos = 1; pos < uris.length; ++pos) {
            uint256 key;
            if (k == numCovering || (i < numOwn && m.sharedLens[i] <= covering[k])) {
                uris[pos] = m.uris[i];
                key = _pinKey(false, ++i);
            } else {
                uris[pos] = _getSharedUri(covering[k], tokenId);
                key = _pinKey(true, covering[k++]);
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
        (bool isShared, uint256 ref) = _resolveIndex(tokenId, index);

        MultiMetadata storage m = _multiMetadatas[tokenId];
        m.pinned = true;
        m.pinnedShared = isShared;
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
            return m.pinnedShared ? _getSharedUri(m.pinRef, tokenId) : _getOwnUri(tokenId, m.pinRef);
        }

        // not floating -> mint uri
        if (!floatWhenUnpinned) return _getMintedMetadataUri(tokenId);

        // floating -> latest of (last own entry, last covering shared entry added after it)
        uint256 numOwn = m.sharedLens.length;
        uint256 lastOwnSharedLen = numOwn == 0 ? 0 : m.sharedLens[numOwn - 1];
        for (uint256 j = _sharedEntries.length; j > lastOwnSharedLen; --j) {
            if (_covers(j - 1, tokenId)) return _getSharedUri(j - 1, tokenId);
        }
        return _getOwnUri(tokenId, numOwn);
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

    /// @notice internal function to append an own entry to a token
    function _pushOwnUri(uint256 tokenId, string memory uri) internal {
        MultiMetadata storage m = _multiMetadatas[tokenId];
        uint256 ownIndex = m.sharedLens.length;
        if (ownIndex >= MAX_TOKEN_URIS) revert TooManyTokenURIs();
        m.sharedLens.push(uint32(_sharedEntries.length));
        m.uris[ownIndex] = uri;
    }

    /// @notice internal function to append an entry to the shared log
    function _pushSharedEntry(uint8 scope, bool appendId, string calldata uri, uint256 fromTokenId, uint256 toTokenId)
        internal
        returns (uint256 entryId)
    {
        entryId = _sharedEntries.length;
        if (entryId >= MAX_SHARED_URIS) revert TooManySharedURIs();
        // token ids are bounded by the mint counter, so they fit in uint112
        _sharedEntries.push(SharedEntry(scope, appendId, uint112(fromTokenId), uint112(toTokenId), uri));
        emit SharedUriAdded(entryId, scope, appendId);
    }

    /// @notice internal function to check if a shared entry covers a token
    function _covers(uint256 entryId, uint256 tokenId) internal view returns (bool) {
        SharedEntry storage entry = _sharedEntries[entryId];
        uint8 scope = entry.scope;
        if (scope == SCOPE_ALL) return tokenId <= entry.toTokenId; // only tokens that existed when it was added
        return tokenId >= entry.fromTokenId && tokenId <= entry.toTokenId; // RANGE
    }

    /// @notice internal function to get a shared entry's uri for a token
    function _getSharedUri(uint256 entryId, uint256 tokenId) internal view returns (string memory) {
        SharedEntry storage entry = _sharedEntries[entryId];
        if (entry.appendId) return string(abi.encodePacked(entry.uri, "/", tokenId.toString()));
        // RANGE written by addTokenUris(uint256[], string): suffix is the position in the token id array
        if (entry.scope == SCOPE_RANGE) {
            return string(abi.encodePacked(entry.uri, "/", (tokenId - entry.fromTokenId).toString()));
        }
        return entry.uri;
    }

    /// @notice internal function to get a token's own uri by reference (0 = mint uri, i = own entry i - 1)
    function _getOwnUri(uint256 tokenId, uint256 ref) internal view returns (string memory) {
        if (ref == 0) return _getMintedMetadataUri(tokenId);
        return _multiMetadatas[tokenId].uris[ref - 1];
    }

    /// @notice internal function to build a comparable key for a pin reference
    function _pinKey(bool isShared, uint256 ref) internal pure returns (uint256) {
        return isShared ? ref | (1 << 255) : ref;
    }

    /// @notice internal function to resolve a merged index (as returned by tokenURIs) to a stable reference
    /// @dev Reverts with InvalidTokenURIIndex if the index is out of range
    /// @return isShared Whether the index points to a shared entry
    /// @return ref Shared entry id if isShared, otherwise own reference (0 = mint uri, i = own entry i - 1)
    function _resolveIndex(uint256 tokenId, uint256 index) internal view returns (bool isShared, uint256 ref) {
        if (index == 0) return (false, 0);
        MultiMetadata storage m = _multiMetadatas[tokenId];
        uint256 numOwn = m.sharedLens.length;
        uint256 numShared = _sharedEntries.length;
        if (index > numOwn + numShared) revert InvalidTokenURIIndex();
        uint256 i = 0;
        uint256 j = 0;
        for (uint256 pos = 1;; ++pos) {
            while (j < numShared && !_covers(j, tokenId)) ++j;
            bool ownNext = i < numOwn && (j == numShared || m.sharedLens[i] <= j);
            if (!ownNext && j == numShared) revert InvalidTokenURIIndex();
            if (pos == index) return ownNext ? (false, i + 1) : (true, j);
            if (ownNext) ++i;
            else ++j;
        }
    }

    /// @notice internal function to emit a metadata update for every minted token
    function _emitAllMetadataUpdate() internal {
        if (_counter > 0) emit BatchMetadataUpdate(1, _counter);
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
