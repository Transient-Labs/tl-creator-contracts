// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @title IMutableMetadata.sol
/// @notice Interface for Mutable Metadata
/// @dev Interface id = 0x34081aa0
/// @dev The previous version (before the rendering contract lock was added in 4.2.0) had interface id 0xa5edeaad.
///      Contracts that implement this version can keep reporting the previous id as well.
/// @custom:version 4.2.0
interface IMutableMetadata {
    /////////////////////////////////////////////////////////////////////
    // Events
    /////////////////////////////////////////////////////////////////////

    /// @dev Event emitted when the rendering contract is permanently locked
    event RenderingContractLocked(address indexed sender, address indexed renderingContract);

    /////////////////////////////////////////////////////////////////////
    // Errors
    /////////////////////////////////////////////////////////////////////

    error NotRenderingContract();

    /// @dev Rendering contract is locked and can't be changed
    error RenderingContractIsLocked();

    /////////////////////////////////////////////////////////////////////
    // Functions
    /////////////////////////////////////////////////////////////////////

    /// @notice Function to mutate the metadata for an ERC-721 token
    /// @dev Must be called by contract owner or admin
    /// @dev MUST emit a `MetadataUpdate` event from ERC-4906
    /// @param tokenId The token to push the metadata update to
    function updateTokenUri(uint256 tokenId, string calldata newUri) external;

    /// @notice Function to set (or unset, with the zero address) the rendering contract
    /// @dev Must be called by contract owner or admin
    /// @dev MUST revert with `RenderingContractIsLocked` once the rendering contract has been locked
    /// @dev MUST emit a `BatchMetadataUpdate` event from ERC-4906 if tokens are minted
    function setRenderingContract(address newRenderingContract) external;

    /// @notice Function to permanently lock the rendering contract (including locking it to the zero address)
    /// @dev Must be called by contract owner or admin. This only freezes which rendering contract is used, not the
    ///      rendering contract's own settings or token uris stored in the nft contract.
    /// @dev MUST revert with `RenderingContractIsLocked` if already locked
    /// @dev MUST emit the `RenderingContractLocked` event
    function lockRenderingContract() external;

    /// @notice Function to see if the rendering contract is locked
    /// @return bool indicating if locked or not
    function renderingContractLocked() external view returns (bool);

    /// @notice Function to emit metadata update events for a single token
    /// @dev Must be called by the rendering contract
    /// @dev MUST emit a `MetadataUpdate` event from ERC-4906
    function emitMetadataUpdateEventSingleToken(uint256 tokenId) external;

    /// @notice Function to emit metadata update events for a batch of tokens
    /// @dev Must be called by the rendering contract
    /// @dev MUST emit a `BatchMetadataUpdate` event from ERC-4906
    function emitMetadataUpdateEventBatchToken(uint256 startTokenId, uint256 endTokenId) external;
}
