// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC7160TLBase} from "./ERC7160TLBase.sol";

/// @title ERC7160TLEditions.sol
/// @notice Sovereign ERC-7160 Editions Creator Contract with Story Inscriptions (shared edition metadata)
/// @dev All logic lives in ERC7160TLBase; this wrapper only fixes the metadata mode
/// @author mpeyfuss
/// @custom:version 4.2.0
contract ERC7160TLEditions is ERC7160TLBase {
    constructor(bool disable) ERC7160TLBase(disable, true) {}
}
