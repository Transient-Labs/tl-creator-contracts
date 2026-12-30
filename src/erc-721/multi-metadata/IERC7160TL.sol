// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @title IERC7160TL.sol
/// @notice Interface for the TL-specific multi-metadata functions of ERC7160TL
/// @dev Interface id = 0x137a96a1
/// @dev Complements the standard IERC7160 (0x06e1bc5b), which covers reads, pinning, and unpinning
/// @author mpeyfuss
/// @custom:version 4.2.0
interface IERC7160TL {
    /// @notice Append a URI for each occurrence of a token ID, in array order.
    /// @dev The token at position i gets baseUri/i. IDs may repeat, and each occurrence counts
    ///      toward the limit of 512 additions per token. Exceeding the limit reverts the whole call.
    /// @dev BaseUriAdded identifies the folder for subsequent updates through ISharedMetadata.
    /// @dev No trailing slash on the base uri
    /// @dev Must be called by contract owner, admin, or approved mint contract
    /// @param tokenIds Array of token ids that get metadata added to them
    /// @param baseUri The base uri of a folder of metadata; file names start at 0 and follow the order of `tokenIds`
    function addTokenUris(uint256[] calldata tokenIds, string calldata baseUri) external;

    /// @notice Update one entry. Single-mint URIs at index 0 are replaced in place.
    /// @dev Once updated individually, an entry ignores future folder changes. Call this function again to revise it.
    /// @dev Must be called by contract owner or admin
    /// @dev `newUri` is used as-is (no file name appended). Other tokens never change, even if they share the uri.
    /// @dev Updating a pinned entry changes its displayed URI and preserves the pin and index.
    ///      Updates are allowed even at the addition limit.
    /// @param tokenId The token id
    /// @param index The index of the uri to update (as returned by tokenURIs); index 0 is the mint uri
    /// @param newUri The new uri
    function updateTokenUri(uint256 tokenId, uint256 index, string calldata newUri) external;

    /// @notice Function to change the unpinned display state
    /// @dev floating means that the last item in the token's uri list will be returned from `tokenURI`
    /// @dev if not floating, the first item (the mint uri) is returned
    /// @param float Bool indicating whether to float or not
    function setUnpinnedFloatState(bool float) external;
}
