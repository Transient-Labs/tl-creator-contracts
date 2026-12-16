// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {IRenderingContract} from "../interfaces/IRenderingContract.sol";

/// @title IERC721TLRendering.sol
/// @notice Interface for setting and permanently locking the rendering contract of ERC721TL
/// @dev Interface id = 0xe1eaebb3
/// @dev `setRenderingContract` is also declared by IMutableMetadata (0xa5edeaad), which ERC721TL reports as well
/// @author mpeyfuss
/// @custom:version 4.2.0
interface IERC721TLRendering {
    /////////////////////////////////////////////////////////////////////
    // Events
    /////////////////////////////////////////////////////////////////////

    /// @dev Event emitted when the rendering contract is permanently locked
    event RenderingContractLocked(address indexed sender, address indexed renderingContract);

    /////////////////////////////////////////////////////////////////////
    // Functions
    /////////////////////////////////////////////////////////////////////

    /// @notice Function to set (or unset, with the zero address) the rendering contract
    /// @dev Must be called by contract owner or admin
    /// @dev Reverts with RenderingContractIsLocked once the rendering contract has been locked
    /// @dev Emits a `BatchMetadataUpdate` event from ERC-4906 if tokens are minted
    function setRenderingContract(address newRenderingContract) external;

    /// @notice Function to get the current rendering contract (zero address if none)
    function renderingContract() external view returns (IRenderingContract);

    /// @notice Function to permanently lock the rendering contract (including locking it to the zero address)
    /// @dev Requires owner or admin. This only freezes which rendering contract is used, not the
    ///      rendering contract's own settings or uris stored in this contract.
    /// @dev MUST emit the RenderingContractLocked event defined in this interface
    function lockRenderingContract() external;

    /// @notice Function to see if the rendering contract is locked
    /// @return bool indicating if locked or not
    function renderingContractLocked() external view returns (bool);
}
