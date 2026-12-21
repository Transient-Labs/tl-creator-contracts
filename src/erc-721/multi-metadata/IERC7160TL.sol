// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @title IERC7160TL.sol
/// @notice Interface for the TL-specific multi-metadata functions of ERC7160TL
/// @dev Interface id = 0x87417a63
/// @dev Complements the standard IERC7160 (0x06e1bc5b), which covers reads, pinning, and unpinning
/// @author mpeyfuss
/// @custom:version 4.2.0
interface IERC7160TL {
    /// @dev How a uri was added to a token
    ///      Mint: set when the token was minted
    ///      TokenIds: `addTokenUris`, each token has its own uri
    ///      FolderRange: `addTokenUrisToRange`, each token has its own uri
    ///      SharedRange: `addUriToRange`, every token in the range has the same uri
    enum UriSource {
        Mint,
        TokenIds,
        FolderRange,
        SharedRange
    }

    /// @dev Where one of a token's uris comes from
    struct TokenUriInfo {
        UriSource source;
        bool isUpdated; // the token has its own version from updateTokenUri, so updateSharedUri doesn't change it. Always false for Mint
        uint256 sourceId; // ranges: index in getUriRanges. TokenIds: id of the addTokenUris call, the same for all of its tokens
        uint256 fromTokenId; // first token id in the range (0 for Mint and TokenIds)
        uint256 toTokenId; // last token id in the range (0 for Mint and TokenIds)
    }

    /// @dev A uri added to a range of token ids
    /// @dev The first three fields pack into one slot, which is all that pinning has to read per range
    struct UriRange {
        uint120 fromTokenId;
        uint120 toTokenId;
        bool isFolder; // true: each token gets uri/(tokenId - fromTokenId), false: every token gets uri as-is
        string uri;
    }

    /// @notice Function to add token uris from a folder to any token ids (same as 4.1.2)
    /// @dev The token at position i in `tokenIds` gets the uri baseUri/i. The base uri is stored once, plus one storage
    ///      slot per token. For consecutive token ids, `addTokenUrisToRange` gives the same uris for much less gas.
    /// @dev No trailing slash on the base uri
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenIds Array of token ids that get metadata added to them
    /// @param baseUri The base uri of a folder of metadata; file names start at 0 and follow the order of `tokenIds`
    function addTokenUris(uint256[] calldata tokenIds, string calldata baseUri) external;

    /// @notice Function to add token uris from a folder to a range of token ids
    /// @dev Each token gets the uri baseUri/(tokenId - fromTokenId). The cost doesn't grow with the size of the range.
    /// @dev Every id in the range has to have been minted, but burned ids are allowed. Reverts at MAX_URI_RANGES.
    /// @dev No trailing slash on the base uri
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param fromTokenId The first token id in the range
    /// @param toTokenId The last token id in the range (inclusive)
    /// @param baseUri The base uri of a folder of metadata; file names start at 0 for `fromTokenId`
    function addTokenUrisToRange(uint256 fromTokenId, uint256 toTokenId, string calldata baseUri) external;

    /// @notice Function to add the same uri to a range of token ids
    /// @dev Every token gets `uri` as-is. The cost doesn't grow with the size of the range. Tokens minted later don't
    ///      get it.
    /// @dev Every id in the range has to have been minted, but burned ids are allowed. Reverts at MAX_URI_RANGES.
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param fromTokenId The first token id in the range
    /// @param toTokenId The last token id in the range (inclusive)
    /// @param uri The uri to add
    function addUriToRange(uint256 fromTokenId, uint256 toTokenId, string calldata uri) external;

    /// @notice Function to update one of a token's uris, for this token only
    /// @dev Requires owner or admin. The index matches tokenURIs, and index 0 is the token's mint uri.
    ///      `newUri` is used as-is (no folder index appended). Other tokens never change, even if they share the uri.
    /// @param tokenId The token id
    /// @param index The index of the uri to update (as returned by tokenURIs)
    /// @param newUri The new uri
    function updateTokenUri(uint256 tokenId, uint256 index, string calldata newUri) external;

    /// @notice Function to update an added uri for every token that the same add call covered
    /// @dev Requires owner or admin. `tokenId` can be any of those tokens, and the index matches tokenURIs for it.
    ///      For `addTokenUris` and `addTokenUrisToRange`, `newUri` is the new base uri and each token keeps its folder
    ///      index. For `addUriToRange`, `newUri` is used as-is.
    ///      Tokens that had this uri updated with `updateTokenUri` keep their own version.
    ///      Index 0 reverts, since mint uris aren't added by these functions.
    /// @param tokenId The token id
    /// @param index The index of the uri to update (as returned by tokenURIs)
    /// @param newUri The new uri, or new base uri
    function updateSharedUri(uint256 tokenId, uint256 index, string calldata newUri) external;

    /// @notice Function to look up where one of a token's uris comes from, and which tokens share it
    /// @param tokenId The token id
    /// @param index The index of the uri (as returned by tokenURIs)
    function getTokenUriInfo(uint256 tokenId, uint256 index) external view returns (TokenUriInfo memory);

    /// @notice Function to get every range of token ids that a uri was added to, in the order they were added
    function getUriRanges() external view returns (UriRange[] memory);

    /// @notice Function to change the unpinned display state
    /// @dev floating means that the last item in the token's uri list will be returned from `tokenURI`
    /// @dev if not floating, the first item (the mint uri) is returned
    /// @param float Bool indicating whether to float or not
    function setUnpinnedFloatState(bool float) external;

    /// @notice Function to get the maximum number of uris a token can have from `addTokenUris`
    function MAX_TOKEN_URIS() external view returns (uint256);

    /// @notice Function to get the maximum number of ranges for the contract; this limits the gas cost of pinning
    function MAX_URI_RANGES() external view returns (uint256);
}
