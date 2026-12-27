// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin-contracts-upgradeable-5.6.1/proxy/utils/Initializable.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {IERC165} from "@openzeppelin-contracts-5.6.1/utils/introspection/IERC165.sol";
import {IGenArtRenderingContract, IRenderingContract} from "../interfaces/IGenArtRenderingContract.sol";
import {ERC721TL} from "../erc-721/ERC721TL.sol";

/// @title Generative Art Rendering Contract Base
/// @notice A rendering contract for generative art (ERC721TL only)
/// @author mpeyfuss
/// @dev DETECTION: this contract reports `type(IGenArtRenderingContract).interfaceId` via ERC-165
///      `supportsInterface`, so backend/indexer systems can read `ERC721TL.renderingContract()` and
///      detect that a given collection is rendered as generative art (vs. a standard/edition renderer).
///
/// @dev RENDER INPUTS (off-chain responsibility):
///      The on-chain `tokenURI` only returns a stable pointer (`<baseUri>/<tokenId>`). The actual mint
///      entropy that drives the art is NOT stored on-chain — it is cheap to derive from the mint
///      transaction and must be injected by the backend as URL query params on the token HTML
///      (`index.html?tokenId=...&blockhash=...`). The renderer (`art.js`) reads them from
///      `window.location.search`. Param names are exact and case-sensitive:
///        - `tokenId`   (REQUIRED) decimal, no leading zeros (`"0"` valid). Uniqueness.
///        - `blockhash` (REQUIRED) `0x` + 64 hex chars (full 32 bytes, do NOT strip leading-zero bytes).
///        - `txHash`    (optional) `0x` + 64 hex chars. Extra entropy.
///        - `minter`    (optional) `0x` + 40 hex chars. Extra entropy.
///        - `gasPrice`  (optional) decimal wei, no unit suffix. Extra entropy.
///        - `gasUsed`   (optional) decimal. Extra entropy.
///        - `seed`      (optional) arbitrary string — a curated FULL override (see `Seed` below).
///
/// @dev DETERMINISM RULES the backend MUST honor (the seed is hashed from the string representation):
///      1. Values are frozen at mint, forever. Once injected for a token they must never change — any
///         change re-rolls that token into completely different art.
///      2. Formatting must be canonical and stable per field, for every token, every time. Case is safe
///         for hex (the renderer lowercases), but nothing else is normalized: keep `0x` prefixes and full
///         widths; decimals have no leading zeros and no unit suffixes.
///      3. Don't change which fields exist for a collection mid-flight. If the artist seeds from `minter`,
///         that field must be present and stable for all tokens.
///
/// @dev SEED OVERRIDE (curated drops): when a token has a `Seed` stored here with `enabled == true`, the
///      backend injects `seed=<value>` verbatim and it fully replaces the field composition above
///      (`tokenId`/`blockhash` are ignored for seeding). Use only for collector-curated drops; leave
///      `Seed` disabled for normal algorithmic mints.
///
/// @dev EXTRA PARAMS: `ExtraParams` are additional artist-defined query
///      params injected alongside the above.
///
/// @dev ACCESS CONTROL & COMPOSABILITY: every mutator is gated by `_isApprovedSender`, which defers to the
///      served NFT — the caller must be `ERC721TL.owner()` or hold `ADMIN_ROLE` on it. The renderer keeps no
///      access list of its own, so helper contracts compose simply by being granted `ADMIN_ROLE` on the NFT
///      (e.g. an admin param-helper, or a collector-seed forwarder that checks `ownerOf(tokenId)` before
///      calling `setSeed`). Note that `ADMIN_ROLE` is NFT-wide: such a helper gains full creator-admin power
///      (mint, royalties, etc.), not a rendering-scoped subset — grant it only to trusted, immutable contracts.
///
/// @dev Inherit GenArtRenderingContractBase and call __GenArtRenderingContract_init from your own initializer.
///      The base has no public initializer. Override _tokenURI to customize rendering after the NFT caller check.
///      The public setters check the NFT owner or admin before calling the internal hooks.
///      Child functions that call these hooks directly must provide their own authorization checks.
/// @custom:version 4.2.0
abstract contract GenArtRenderingContractBase is Initializable, IGenArtRenderingContract {
    /////////////////////////////////////////////////////////////////////
    // TYPES
    /////////////////////////////////////////////////////////////////////

    using Strings for uint256;

    /////////////////////////////////////////////////////////////////////
    // STORAGE
    /////////////////////////////////////////////////////////////////////

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");

    /// @custom:storage-location erc7201:transientlabs.storage.GenArtRenderingContract
    struct GenArtRenderingContractStorage {
        address nftContract;
        mapping(uint256 tokenId => ExtraParams[]) extraParams;
        mapping(uint256 tokenId => Seed) seeds;
        string baseUri;
        string scriptUri;
        uint256 activeScriptVersion;
    }

    // keccak256(abi.encode(uint256(keccak256("transientlabs.storage.GenArtRenderingContract")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant GenArtRenderingContractStorageLocation =
        0x21365de817a3f9df7cbdff7defb72553622475ebe6a3fed56cd31d1359ad8400;

    /// @dev Access the renderer's ERC-7201 namespace independently of child storage.
    function _getGenArtRenderingContractStorage() internal pure returns (GenArtRenderingContractStorage storage $) {
        assembly ("memory-safe") {
            $.slot := GenArtRenderingContractStorageLocation
        }
    }

    /////////////////////////////////////////////////////////////////////
    // ERRORS
    /////////////////////////////////////////////////////////////////////

    error InvalidAddress();
    error InvalidScriptVersion();
    error NotApprovedSender();
    error NotNftContract();

    /////////////////////////////////////////////////////////////////////
    // CONSTRUCTOR
    /////////////////////////////////////////////////////////////////////

    /// @param disable Boolean to disable initialization for the implementation contract
    constructor(bool disable) {
        if (disable) _disableInitializers();
    }

    /////////////////////////////////////////////////////////////////////
    // INITIALIZER
    /////////////////////////////////////////////////////////////////////

    /// @notice Initialization logic for GenArtRenderingContract
    /// @dev Call this from a child's initializer (the child initializer must be guarded by `initializer`)
    /// @param initNftContract The nft contract this renderer serves
    /// @param initBaseUri The base uri used to build the token pointer (`<baseUri>/<tokenId>`)
    function __GenArtRenderingContract_init(address initNftContract, string memory initBaseUri)
        internal
        virtual
        onlyInitializing
    {
        if (initNftContract == address(0) || initNftContract.code.length == 0) revert InvalidAddress();
        GenArtRenderingContractStorage storage $ = _getGenArtRenderingContractStorage();
        $.nftContract = initNftContract;
        $.activeScriptVersion = 1;
        $.baseUri = initBaseUri;

        // no metadata refresh: this renderer isn't set on the nft contract yet
        emit BaseUriSet(initBaseUri);
    }

    /////////////////////////////////////////////////////////////////////
    // SETTER FUNCTIONS
    /////////////////////////////////////////////////////////////////////

    /// @notice Sets the base uri used to build each token pointer (`<baseUri>/<tokenId>`)
    /// @dev Restricted to the nft owner or an admin. Refreshes all token metadata so marketplaces re-fetch.
    ///      Repoint here to migrate the live render target (e.g. backend -> `ipfs://<CID>` after mint-out).
    /// @param newBaseUri The new base uri (should NOT end in a slash)
    function setBaseUri(string calldata newBaseUri) public {
        if (!_isApprovedSender(msg.sender)) revert NotApprovedSender();

        _setBaseUri(newBaseUri);
    }

    /// @notice Sets the convenience pointer to the generative script (e.g. an https/ipfs url)
    /// @dev Restricted to the nft owner or an admin. Refreshes all token metadata so marketplaces re-fetch.
    ///      This is a mutable pointer; the immutable archive of the script lives in `GenerativeScriptChunk` logs.
    /// @param newScriptUri The new script uri
    function setScriptUri(string calldata newScriptUri) public {
        if (!_isApprovedSender(msg.sender)) revert NotApprovedSender();

        _setScriptUri(newScriptUri);
    }

    /// @notice Sets the artist-defined extra query params for a single token, replacing any prior set
    /// @dev Restricted to the nft owner or an admin. Refreshes the token's metadata so marketplaces re-fetch.
    ///      Passing an empty array clears the token's extra params.
    /// @param tokenId The token to set extra params for
    /// @param extraParams The full list of extra params to store (overwrites the previous list)
    function setExtraParams(uint256 tokenId, ExtraParams[] calldata extraParams) public {
        if (!_isApprovedSender(msg.sender)) revert NotApprovedSender();

        _setExtraParams(tokenId, extraParams);
    }

    /// @notice Sets the curated seed override for a single token (for collector-curated drops)
    /// @dev Restricted to the nft owner or an admin. Refreshes the token's metadata so marketplaces re-fetch.
    ///      When `seed.enabled` is true the backend injects `seed=<value>` verbatim, fully replacing the
    ///      `tokenId`/`blockhash` entropy composition. Leave disabled for normal algorithmic mints.
    ///      It should be set *after* the token is minted.
    /// @param tokenId The token to set the seed for
    /// @param seed The seed override (`enabled` toggles it; `seed` is the override value)
    function setSeed(uint256 tokenId, Seed calldata seed) public {
        if (!_isApprovedSender(msg.sender)) revert NotApprovedSender();

        _setSeed(tokenId, seed);
    }

    /// @notice Stores one chunk of the generative script in event logs as a permanent on-chain archive
    /// @dev Restricted to the nft owner or an admin. Emits only an event (not readable on-chain). `chunkIndex`
    ///      is the 0-based position of this chunk within `version`; off-chain reassembly concatenates all
    ///      chunks for a version in ascending `chunkIndex` order. Chunking is required because a full script
    ///      exceeds per-tx limits.
    /// @param version The script revision this chunk belongs to
    /// @param chunkIndex The 0-based position of this chunk within `version`
    /// @param chunk The raw script bytes for this chunk
    function storeScriptChunk(uint256 version, uint256 chunkIndex, bytes memory chunk) public {
        if (!_isApprovedSender(msg.sender)) revert NotApprovedSender();

        _storeScriptChunk(version, chunkIndex, chunk);
    }

    /// @notice Sets the canonical script version off-chain renderers should assemble & run
    /// @dev Restricted to the nft owner or an admin. Refreshes all token metadata so the new version is
    ///      picked up. Version 0 is reserved as "unset" and rejected.
    /// @param version The script version to make canonical (must be non-zero)
    function setActiveScriptVersion(uint256 version) public {
        if (!_isApprovedSender(msg.sender)) revert NotApprovedSender();

        _setActiveScriptVersion(version);
    }

    /////////////////////////////////////////////////////////////////////
    // TOKEN URI FUNCTION
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IRenderingContract
    /// @dev Returns the base uri + `/` + <tokenId>
    /// @dev Checks the caller with `_checkNftContract`, then returns `_tokenURI(tokenId)`
    function tokenURI(uint256 tokenId) public view returns (string memory) {
        _checkNftContract();
        return _tokenURI(tokenId);
    }

    /////////////////////////////////////////////////////////////////////
    // GEN ART READ FUNCTIONS
    /////////////////////////////////////////////////////////////////////

    /// @notice The NFT contract served by this renderer.
    function nftContract() public view returns (address) {
        return _getGenArtRenderingContractStorage().nftContract;
    }

    /// @inheritdoc IGenArtRenderingContract
    function getActiveScriptVersion() public view virtual returns (uint256) {
        return _getGenArtRenderingContractStorage().activeScriptVersion;
    }

    /// @inheritdoc IGenArtRenderingContract
    function getBaseUri() public view virtual returns (string memory) {
        return _getGenArtRenderingContractStorage().baseUri;
    }

    /// @inheritdoc IGenArtRenderingContract
    function getExtraParams(uint256 tokenId) public view virtual returns (ExtraParams[] memory) {
        return _getGenArtRenderingContractStorage().extraParams[tokenId];
    }

    /// @inheritdoc IGenArtRenderingContract
    function getScriptUri() public view virtual returns (string memory) {
        return _getGenArtRenderingContractStorage().scriptUri;
    }

    /// @inheritdoc IGenArtRenderingContract
    function getSeed(uint256 tokenId) public view virtual returns (Seed memory) {
        return _getGenArtRenderingContractStorage().seeds[tokenId];
    }

    /////////////////////////////////////////////////////////////////////
    // ERC-165
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view virtual returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(IRenderingContract).interfaceId
            || interfaceId == type(IGenArtRenderingContract).interfaceId;
    }

    /////////////////////////////////////////////////////////////////////
    // INTERNAL FUNCTIONS
    /////////////////////////////////////////////////////////////////////

    /// @notice Function to get the highest token id minted on the nft contract
    /// @dev Uses totalMinted (v4.2.0+) so burned tokens don't cause the last token ids to be skipped (#69).
    ///      Falls back to a large upper bound for older nft contracts without totalMinted.
    function _totalMinted(ERC721TL nft) internal view virtual returns (uint256) {
        try nft.totalMinted() returns (uint256 minted) {
            return minted;
        } catch {
            return type(uint32).max;
        }
    }

    /// @dev Checks the nft contract to verify that the sender is either the owner or an admin.
    ///      Not virtual: children can't change who may call the setters.
    function _isApprovedSender(address sender) internal view returns (bool) {
        ERC721TL nft = ERC721TL(nftContract());
        return nft.owner() == sender || nft.hasRole(ADMIN_ROLE, sender);
    }

    /// @notice Reverts unless the caller is the nft contract this renderer serves
    /// @dev Not virtual: children can't change who may call `tokenURI`
    function _checkNftContract() internal view {
        if (msg.sender != nftContract()) revert NotNftContract();
    }

    /// @notice Builds the uri for a token, without the caller check
    /// @dev Override to change rendering
    function _tokenURI(uint256 tokenId) internal view virtual returns (string memory) {
        return string(abi.encodePacked(_getGenArtRenderingContractStorage().baseUri, "/", tokenId.toString()));
    }

    /// @notice Asks the nft contract to emit a batch metadata update for all minted tokens
    function _refreshAllMetadata() internal virtual {
        ERC721TL nft = ERC721TL(nftContract());
        uint256 minted = _totalMinted(nft);
        if (minted > 0) nft.emitMetadataUpdateEventBatchToken(1, minted);
    }

    /// @notice Sets the base uri, refreshes all token metadata and emits BaseUriSet
    /// @dev Does not check the caller
    function _setBaseUri(string memory newBaseUri) internal virtual {
        _getGenArtRenderingContractStorage().baseUri = newBaseUri;
        _refreshAllMetadata();
        emit BaseUriSet(newBaseUri);
    }

    /// @notice Sets the script uri, refreshes all token metadata and emits ScriptUriSet
    /// @dev Does not check the caller
    function _setScriptUri(string memory newScriptUri) internal virtual {
        _getGenArtRenderingContractStorage().scriptUri = newScriptUri;
        _refreshAllMetadata();
        emit ScriptUriSet(newScriptUri);
    }

    /// @notice Replaces a token's extra params, refreshes the token's metadata and emits ExtraParamsSet
    /// @dev Does not check the caller
    function _setExtraParams(uint256 tokenId, ExtraParams[] memory extraParams) internal virtual {
        GenArtRenderingContractStorage storage $ = _getGenArtRenderingContractStorage();
        delete $.extraParams[tokenId];
        for (uint256 i; i < extraParams.length; ++i) {
            $.extraParams[tokenId].push(extraParams[i]);
        }

        ERC721TL(nftContract()).emitMetadataUpdateEventSingleToken(tokenId);

        emit ExtraParamsSet(tokenId, extraParams);
    }

    /// @notice Sets a token's seed override, refreshes the token's metadata and emits SeedSet
    /// @dev Does not check the caller
    function _setSeed(uint256 tokenId, Seed memory seed) internal virtual {
        _getGenArtRenderingContractStorage().seeds[tokenId] = seed;

        ERC721TL(nftContract()).emitMetadataUpdateEventSingleToken(tokenId);

        emit SeedSet(tokenId, seed.enabled, seed.seed);
    }

    /// @notice Sets the active script version, refreshes all token metadata and emits ActiveScriptVersionSet
    /// @dev Does not check the caller. Reverts with InvalidScriptVersion if `version` is 0.
    function _setActiveScriptVersion(uint256 version) internal virtual {
        if (version == 0) revert InvalidScriptVersion();

        _getGenArtRenderingContractStorage().activeScriptVersion = version;
        _refreshAllMetadata();

        emit ActiveScriptVersionSet(version);
    }

    /// @notice Emits a GenerativeScriptChunk event
    /// @dev Does not check the caller
    function _storeScriptChunk(uint256 version, uint256 chunkIndex, bytes memory chunk) internal virtual {
        emit GenerativeScriptChunk(version, chunkIndex, chunk);
    }
}

/// @title Generative Art Rendering Contract
/// @notice Deploy directly or as an ERC-1167 clone. For a custom initializer, inherit GenArtRenderingContractBase.
/// @custom:version 4.2.0
contract GenArtRenderingContract is GenArtRenderingContractBase {
    /// @param disable Disable initialization on the implementation when deploying for clones.
    constructor(bool disable) GenArtRenderingContractBase(disable) {}

    /// @notice Initialize the renderer for one NFT contract.
    /// @param initNftContract The nft contract this renderer serves
    /// @param initBaseUri The base uri used to build the token pointer (`<baseUri>/<tokenId>`)
    function initialize(address initNftContract, string memory initBaseUri) external initializer {
        __GenArtRenderingContract_init(initNftContract, initBaseUri);
    }
}
