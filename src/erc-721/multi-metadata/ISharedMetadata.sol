// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @notice Shared metadata folders for ERC7160TL.
/// @dev Interface id = 0x4b1f5561
/// @custom:version 4.2.0
interface ISharedMetadata {
    /// @notice A batch mint, airdrop or metadata addition created a new folder with a unique zero-based index.
    event BaseUriAdded(uint256 indexed baseUriIndex, string baseUri);

    /// @notice The folder changed for every entry that references this index.
    event BaseUriUpdated(uint256 indexed baseUriIndex, string baseUri);

    /// @notice Replace a folder while preserving file numbers, individual overrides and pins.
    /// @dev Owner or admin only. Emits BaseUriUpdated and an ERC-4906 batch refresh for all minted IDs.
    /// @param baseUriIndex The folder index emitted by BaseUriAdded.
    /// @param newBaseUri The replacement folder URI without a trailing slash.
    function updateBaseUri(uint256 baseUriIndex, string calldata newBaseUri) external;
}
