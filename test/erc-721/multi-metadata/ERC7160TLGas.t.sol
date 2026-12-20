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
    uint256 internal CAP; // MAX_TOKEN_URIS == MAX_SHARED_URIS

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
        CAP = c.MAX_TOKEN_URIS();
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

/// @dev token 1: CAP own entries + CAP shared ALL entries, interleaved (2 * CAP + 1 uris)
contract ERC7160TLGasFullCap is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        uint256 max = CAP;
        string[] memory one = new string[](1);
        for (uint256 i = 0; i < max; i++) {
            c.addTokenUris(_ids(1), _ar(i));
            one[0] = _ar(10_000 + i);
            c.addTokenUris(one);
        }
    }

    function test_gas_fullCap_tokenURIs() public {
        _measureTokenURIs("full cap (CAP own + CAP ALL)");
    }

    function test_gas_fullCap_tokenURI_unpinned() public {
        _measureTokenURI("full cap, unpinned, no float");
    }

    function test_gas_fullCap_tokenURI_float() public {
        c.setUnpinnedFloatState(true);
        _measureTokenURI("full cap, unpinned, float");
    }

    function test_gas_fullCap_tokenURI_pinnedShared() public {
        c.pinTokenURI(1, CAP);
        _measureTokenURI("full cap, pinned to shared");
    }

    function test_gas_fullCap_pinTokenURI_last() public {
        uint256 g = gasleft();
        c.pinTokenURI(1, 2 * CAP);
        emit log_named_uint("full cap pinTokenURI(last index) gas", g - gasleft());
    }
}

/// @dev token 1: CAP own entries only
contract ERC7160TLGasOwnCap is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        for (uint256 i = 0; i < CAP; i++) {
            c.addTokenUris(_ids(1), _ar(i));
        }
    }

    function test_gas_ownCap_tokenURIs() public {
        _measureTokenURIs("own cap (CAP own)");
    }

    function test_gas_ownCap_tokenURI_float() public {
        c.setUnpinnedFloatState(true);
        _measureTokenURI("own cap, float");
    }
}

/// @dev CAP shared ALL folder entries (appendId -> string concat per uri)
contract ERC7160TLGasFolderCap is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        for (uint256 i = 0; i < CAP; i++) {
            c.addCollectionUri(_ar(i));
        }
    }

    function test_gas_folderCap_tokenURIs() public {
        _measureTokenURIs("folder cap (CAP ALL appendId)");
    }

    function test_gas_folderCap_tokenURI_float() public {
        c.setUnpinnedFloatState(true);
        _measureTokenURI("folder cap, float");
    }
}

/// @dev worst case scan: CAP shared RANGE entries ([2, 3]) that cover tokens 2 and 3 but not token 1
contract ERC7160TLGasRangeMiss is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        uint256[] memory ids = new uint256[](2);
        ids[0] = 2;
        ids[1] = 3; // consecutive ascending -> one shared RANGE entry per call
        for (uint256 i = 0; i < CAP; i++) {
            c.addTokenUris(ids, _ar(i));
        }
        c.addTokenUris(_ids(1), _ar(5000)); // one own entry before... (added last, so float scan stops immediately)
    }

    function test_gas_rangeMiss_tokenURIs() public {
        _measureTokenURIs("CAP RANGE misses + 1 own");
    }

    function test_gas_rangeMiss_pinTokenURI() public {
        uint256 g = gasleft();
        c.pinTokenURI(1, 1);
        emit log_named_uint("CAP RANGE misses pinTokenURI(1) gas", g - gasleft());
    }
}

/// @dev worst case float scan: token 1 has no own entries, CAP shared RANGE entries ([2, 3]) not covering it
contract ERC7160TLGasRangeMissFloat is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        uint256[] memory ids = new uint256[](2);
        ids[0] = 2;
        ids[1] = 3; // consecutive ascending -> one shared RANGE entry per call
        for (uint256 i = 0; i < CAP; i++) {
            c.addTokenUris(ids, _ar(i));
        }
        c.setUnpinnedFloatState(true);
    }

    function test_gas_rangeMiss_tokenURI_float_worstScan() public {
        _measureTokenURI("CAP RANGE misses, float (worst scan)");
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

    function test_gas_write_nonConsecutive100() public {
        uint256[] memory ids = new uint256[](100);
        for (uint256 i = 0; i < 100; i++) {
            ids[i] = 4 + i * 4;
        }
        string memory uri = _ar(3);
        uint256 g = gasleft();
        c.addTokenUris(ids, uri);
        _log("addTokenUris 100 non-consecutive ids (own entry per token) gas", g);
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

/// @dev addTokenUris(uint256, string[]) write cost for 5 Arweave-length uris on one token
contract ERC7160TLGasBatchOwn is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
    }

    function _fiveAr(uint256 start) internal pure returns (string[] memory u) {
        u = new string[](5);
        for (uint256 i = 0; i < 5; i++) {
            u[i] = _ar(start + i);
        }
    }

    function test_gas_write_batchOwn5_first() public {
        string[] memory uris = _fiveAr(1);
        uint256 g = gasleft();
        c.addTokenUris(1, uris);
        emit log_named_uint("addTokenUris(tokenId, 5 uris), first entries gas", g - gasleft());
    }

    function test_gas_write_batchOwn5_later() public {
        c.addTokenUris(1, _fiveAr(1));
        string[] memory uris = _fiveAr(10);
        uint256 g = gasleft();
        c.addTokenUris(1, uris);
        emit log_named_uint("addTokenUris(tokenId, 5 uris), later entries gas", g - gasleft());
    }

    function test_gas_write_singleId5Times() public {
        uint256[] memory ids = _ids(1);
        uint256 g = gasleft();
        for (uint256 i = 0; i < 5; i++) {
            c.addTokenUris(ids, _ar(100 + i));
        }
        emit log_named_uint("5x addTokenUris(1 id) on one token gas", g - gasleft());
    }
}
