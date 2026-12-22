// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

/// @title IERC721TLSupply.sol
/// @notice Interface for supply counters of ERC-721 based TL creator contracts
/// @dev Interface id = 0x62b7a7e8
/// @author mpeyfuss
/// @custom:version 4.2.0
interface IERC721TLSupply {
    /// @notice Function to get the current supply of tokens (minted minus burned)
    function totalSupply() external view returns (uint256);

    /// @notice Function to get the total number of tokens ever minted (including burned tokens)
    /// @dev Token ids are sequential, so this is also the highest token id minted
    function totalMinted() external view returns (uint256);

    /// @notice Function to get the total number of tokens burned
    function totalBurned() external view returns (uint256);
}
