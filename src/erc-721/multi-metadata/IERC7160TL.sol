// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @title IERC7160TL.sol
/// @notice Interface for the TL-specific multi-metadata functions of ERC7160TL
/// @dev Interface id = 0x33fccb0e
/// @dev Complements the standard IERC7160 (0x06e1bc5b), which covers reads, pinning, and unpinning
/// @author mpeyfuss
/// @custom:version 4.2.0
interface IERC7160TL {
    /////////////////////////////////////////////////////////////////////
    // Events
    /////////////////////////////////////////////////////////////////////

    /// @dev Event emitted when an entry is appended to the shared metadata log
    event SharedUriAdded(uint256 indexed entryId, uint8 scope, bool appendId);

    /////////////////////////////////////////////////////////////////////
    // Functions
    /////////////////////////////////////////////////////////////////////

    /// @notice Function to add token uris from a folder
    /// @dev The token at position i in `tokenIds` gets the uri uri/i (its folder index), as in 4.1.2.
    ///      One token id: appends an own entry `uri/0` to that token.
    ///      Consecutive ascending token ids: appends ONE shared RANGE entry (unless the shared log is full,
    ///      in which case it falls back to own entries), so each token resolves to uri/(tokenId - first).
    ///      Any other order, or repeated ids: appends an own entry `uri/i` to each token.
    /// @dev No trailing slash on the uri
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenIds Array of token ids that get metadata added to them
    /// @param uri The base uri of a folder of metadata; file names start at 0 and follow the order of `tokenIds`
    function addTokenUris(uint256[] calldata tokenIds, string calldata uri) external;

    /// @notice Function to add several uris to a single token in one transaction
    /// @dev Appends each uri, as-is, as one of the token's own entries, in order. Emits a single MetadataUpdate
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenId The token id that gets the uris
    /// @param uris Array of uris to append (must be non-empty, and no uri may be empty)
    function addTokenUris(uint256 tokenId, string[] calldata uris) external;

    /// @notice Function to add uris shared by every token (collection-wide, e.g. editions)
    /// @dev Each uri is appended to the shared log as an ALL entry, used as-is.
    ///      Only tokens minted so far are covered; tokens minted later don't see it.
    /// @dev Reverts with NoTokensMinted if no tokens have been minted yet
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenUris Array of token uris to add
    function addTokenUris(string[] calldata tokenUris) external;

    /// @notice Function to add a folder uri for every token minted so far (each covered token resolves to baseUri/tokenId)
    /// @dev Only tokens minted so far are covered; tokens minted later don't see it
    /// @dev Reverts with NoTokensMinted if no tokens have been minted yet
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @dev No trailing slash on the base uri
    /// @param baseUri The folder base uri
    function addCollectionUri(string calldata baseUri) external;

    /// @notice Function to update one of a token's own uris
    /// @dev Requires owner or admin. The index matches tokenURIs. Index 0 is the mint uri.
    ///      Reverts with CannotUpdateSharedURI if the index points to a shared entry (use updateSharedUri).
    /// @param tokenId The token id
    /// @param index The index of the uri to update (as returned by tokenURIs)
    /// @param newUri The new uri
    function updateTokenUri(uint256 tokenId, uint256 index, string calldata newUri) external;

    /// @notice Function to update a shared entry's uri (scope and appendId are unchanged)
    /// @dev Requires owner or admin
    /// @param entryId The shared entry id (see SharedUriAdded, resolveTokenUriIndex, or getSharedEntry)
    /// @param newUri The new uri
    function updateSharedUri(uint256 entryId, string calldata newUri) external;

    /// @notice Function to resolve a token's merged uri index (as returned by tokenURIs) to its backing entry
    /// @dev Reverts with TokenDoesntExist if the token doesn't exist, or InvalidTokenURIIndex if out of range
    /// @param tokenId The token id
    /// @param index The merged index from tokenURIs
    /// @return isShared Whether the index points to a shared entry
    /// @return ref Shared entry id if isShared, otherwise own reference (0 = mint uri, i = own entry i - 1)
    function resolveTokenUriIndex(uint256 tokenId, uint256 index) external view returns (bool isShared, uint256 ref);

    /// @notice Function to get the number of entries in the shared metadata log
    function getSharedEntryCount() external view returns (uint256);

    /// @notice Function to get a shared entry by id
    /// @dev Reverts with SharedURIDoesntExist if entryId is out of range
    /// @param entryId The shared entry id
    /// @return scope 0 for ALL, 1 for RANGE
    /// @return appendId True if uri resolves to uri/tokenId; RANGE with false resolves to uri/(tokenId - fromTokenId)
    /// @return fromTokenId First token id covered (RANGE only; 0 for ALL)
    /// @return toTokenId Last token id covered (RANGE: last id; ALL: totalMinted when the entry was added)
    /// @return uri The stored uri or base uri
    function getSharedEntry(uint256 entryId)
        external
        view
        returns (uint8 scope, bool appendId, uint112 fromTokenId, uint112 toTokenId, string memory uri);

    /// @notice Function to change the unpinned display state
    /// @dev floating means that the last item in the token's uri list will be returned from `tokenURI`
    /// @dev if not floating, the first item (the mint uri) is returned
    /// @param float Bool indicating whether to float or not
    function setUnpinnedFloatState(bool float) external;

    /// @notice Function to get the maximum number of own entries a token can have
    function MAX_TOKEN_URIS() external view returns (uint256);

    /// @notice Function to get the maximum number of entries in the shared metadata log
    function MAX_SHARED_URIS() external view returns (uint256);
}
