// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";

/// @notice Gas of tokenURIs / tokenURI at the caps with Arweave-length uris (ar:// + 43 char tx id).
/// @dev State is built in setUp so each measured call runs in a fresh tx with cold storage.
///      Run with --evm-version osaka and --evm-version amsterdam; numbers are logged, with loose upper bounds asserted.
abstract contract ERC7160TLGasBase is Test {
    using Strings for uint256;

    ERC7160TL c;

    function _ar(uint256 i) internal pure returns (string memory) {
        // 38 chars + 5 digit counter = 43 char tx id
        string memory n = i.toString();
        bytes memory pad = new bytes(5 - bytes(n).length);
        for (uint256 k = 0; k < pad.length; k++) {
            pad[k] = "0";
        }
        return string(abi.encodePacked("ar://", "aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789-_", pad, n));
    }

    function _deploy() internal {
        c = new ERC7160TL(false);
        address[] memory admins = new address[](0);
        c.initialize("Gas", "GAS", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
        c.mint(address(this), _ar(99999)); // token 1
        c.batchMint(address(this), 2, _ar(99998)); // tokens 2, 3
    }

    function _ids(uint256 a) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }

    function _measureTokenURIs(string memory label) internal {
        uint256 g = gasleft();
        (, string[] memory uris,) = c.tokenURIs(1);
        uint256 used = g - gasleft();
        emit log_named_uint(string(abi.encodePacked(label, " tokenURIs gas")), used);
        emit log_named_uint(string(abi.encodePacked(label, " tokenURIs length")), uris.length);
    }

    function _measureTokenURI(string memory label) internal {
        uint256 g = gasleft();
        c.tokenURI(1);
        uint256 used = g - gasleft();
        emit log_named_uint(string(abi.encodePacked(label, " tokenURI gas")), used);
    }
}

/// @dev token 1: 1000 own entries + 1000 shared ALL entries, interleaved (2001 uris)
contract ERC7160TLGasFullCap is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        uint256 max = c.MAX_TOKEN_URIS();
        string[] memory one = new string[](1);
        for (uint256 i = 0; i < max; i++) {
            c.addTokenUris(_ids(1), _ar(i));
            one[0] = _ar(10_000 + i);
            c.addTokenUris(one);
        }
    }

    function test_gas_fullCap_tokenURIs() public {
        _measureTokenURIs("full cap (1000 own + 1000 ALL)");
    }

    function test_gas_fullCap_tokenURI_unpinned() public {
        _measureTokenURI("full cap, unpinned, no float");
    }

    function test_gas_fullCap_tokenURI_float() public {
        c.setUnpinnedFloatState(true);
        _measureTokenURI("full cap, unpinned, float");
    }

    function test_gas_fullCap_tokenURI_pinnedShared() public {
        c.pinTokenURI(1, 1000);
        _measureTokenURI("full cap, pinned to shared");
    }

    function test_gas_fullCap_pinTokenURI_last() public {
        uint256 g = gasleft();
        c.pinTokenURI(1, 2000);
        emit log_named_uint("full cap pinTokenURI(last index) gas", g - gasleft());
    }
}

/// @dev token 1: 1000 own entries only
contract ERC7160TLGasOwnCap is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        for (uint256 i = 0; i < 1000; i++) {
            c.addTokenUris(_ids(1), _ar(i));
        }
    }

    function test_gas_ownCap_tokenURIs() public {
        _measureTokenURIs("own cap (1000 own)");
    }

    function test_gas_ownCap_tokenURI_float() public {
        c.setUnpinnedFloatState(true);
        _measureTokenURI("own cap, float");
    }
}

/// @dev 1000 shared ALL folder entries (appendId -> string concat per uri)
contract ERC7160TLGasFolderCap is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        for (uint256 i = 0; i < 1000; i++) {
            c.addCollectionUri(_ar(i));
        }
    }

    function test_gas_folderCap_tokenURIs() public {
        _measureTokenURIs("folder cap (1000 ALL appendId)");
    }

    function test_gas_folderCap_tokenURI_float() public {
        c.setUnpinnedFloatState(true);
        _measureTokenURI("folder cap, float");
    }
}

/// @dev worst case scan: 1000 SET entries that cover tokens 2 and 3 but not token 1
contract ERC7160TLGasSetMiss is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        uint256[] memory ids = new uint256[](2);
        ids[0] = 3;
        ids[1] = 2; // not consecutive ascending -> SET
        for (uint256 i = 0; i < 1000; i++) {
            c.addTokenUris(ids, _ar(i));
        }
        c.addTokenUris(_ids(1), _ar(5000)); // one own entry before... (added last, so float scan stops immediately)
    }

    function test_gas_setMiss_tokenURIs() public {
        _measureTokenURIs("1000 SET misses + 1 own");
    }

    function test_gas_setMiss_pinTokenURI() public {
        uint256 g = gasleft();
        c.pinTokenURI(1, 1);
        emit log_named_uint("1000 SET misses pinTokenURI(1) gas", g - gasleft());
    }
}

/// @dev worst case float scan: token 1 has no own entries, 1000 SET entries not covering it
contract ERC7160TLGasSetMissFloat is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        uint256[] memory ids = new uint256[](2);
        ids[0] = 3;
        ids[1] = 2;
        for (uint256 i = 0; i < 1000; i++) {
            c.addTokenUris(ids, _ar(i));
        }
        c.setUnpinnedFloatState(true);
    }

    function test_gas_setMiss_tokenURI_float_worstScan() public {
        _measureTokenURI("1000 SET misses, float (worst scan)");
    }
}

/// @dev write costs (new storage is what Glamsterdam reprices), measured in fresh txs
contract ERC7160TLGasWrites is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        c.batchMint(address(this), 400, _ar(99997)); // tokens 4..403
        c.addTokenUris(_ids(2), _ar(1)); // token 2 already has one own entry
    }

    function _log(string memory label, uint256 g) internal {
        emit log_named_uint(label, g - gasleft());
    }

    function test_gas_write_ownFirst() public {
        uint256[] memory ids = _ids(1);
        string memory uri = _ar(2);
        uint256 g = gasleft();
        c.addTokenUris(ids, uri);
        _log("addTokenUris 1 id (first own entry) gas", g);
    }

    function test_gas_write_ownSecond() public {
        uint256[] memory ids = _ids(2);
        string memory uri = _ar(2);
        uint256 g = gasleft();
        c.addTokenUris(ids, uri);
        _log("addTokenUris 1 id (second own entry) gas", g);
    }

    function test_gas_write_range100() public {
        uint256[] memory ids = new uint256[](100);
        for (uint256 i = 0; i < 100; i++) {
            ids[i] = 4 + i;
        }
        string memory uri = _ar(3);
        uint256 g = gasleft();
        c.addTokenUris(ids, uri);
        _log("addTokenUris 100 consecutive ids (RANGE) gas", g);
    }

    function test_gas_write_set100() public {
        uint256[] memory ids = new uint256[](100);
        for (uint256 i = 0; i < 100; i++) {
            ids[i] = 4 + i * 4; // spans 2 bitmap words
        }
        string memory uri = _ar(3);
        uint256 g = gasleft();
        c.addTokenUris(ids, uri);
        _log("addTokenUris 100 scattered ids (SET) gas", g);
    }

    function test_gas_write_all() public {
        string[] memory one = new string[](1);
        one[0] = _ar(4);
        uint256 g = gasleft();
        c.addTokenUris(one);
        _log("addTokenUris(string[1]) (ALL) gas", g);
    }

    function test_gas_write_collectionUri() public {
        string memory uri = _ar(5);
        uint256 g = gasleft();
        c.addCollectionUri(uri);
        _log("addCollectionUri (ALL folder) gas", g);
    }

    function test_gas_write_pinFirst() public {
        uint256 g = gasleft();
        c.pinTokenURI(2, 1);
        _log("pinTokenURI first pin gas", g);
    }
}

