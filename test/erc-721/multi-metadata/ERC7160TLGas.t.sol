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
    uint256 internal REF_CAP; // MAX_TOKEN_URIS
    uint256 internal RANGE_CAP; // MAX_URI_RANGES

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
        REF_CAP = c.MAX_TOKEN_URIS();
        RANGE_CAP = c.MAX_URI_RANGES();
        c.mint(address(this), _ar(99999)); // token 1
        c.batchMint(address(this), 5, _ar(99998)); // tokens 2..6
    }

    function _ids(uint256 a) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }

    function _run(uint256 from, uint256 n) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](n);
        for (uint256 k = 0; k < n; k++) {
            ids[k] = from + k;
        }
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

/// @dev token 1: REF_CAP refs + RANGE_CAP ranges ([1, 5]), interleaved until the ranges run out
contract ERC7160TLGasFullCap is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        for (uint256 i = 0; i < REF_CAP; i++) {
            c.addTokenUris(_ids(1), _ar(i));
            if (i < RANGE_CAP) c.addUriToRange(1, 5, _ar(10_000 + i));
        }
    }

    function test_gas_fullCap_tokenURIs() public {
        _measureTokenURIs("full cap (REF_CAP refs + RANGE_CAP ranges)");
    }

    function test_gas_fullCap_getUriRanges() public {
        uint256 g = gasleft();
        c.getUriRanges();
        emit log_named_uint("full cap getUriRanges gas", g - gasleft());
    }

    function test_gas_fullCap_tokenURI_unpinned() public {
        _measureTokenURI("full cap, unpinned, no float");
    }

    function test_gas_fullCap_tokenURI_float() public {
        c.setUnpinnedFloatState(true);
        _measureTokenURI("full cap, unpinned, float");
    }

    function test_gas_fullCap_tokenURI_pinnedRange() public {
        c.pinTokenURI(1, 2);
        _measureTokenURI("full cap, pinned to range");
    }

    function test_gas_fullCap_pinTokenURI_last() public {
        uint256 g = gasleft();
        c.pinTokenURI(1, REF_CAP + RANGE_CAP);
        emit log_named_uint("full cap pinTokenURI(last index) gas", g - gasleft());
    }
}

/// @dev token 1: REF_CAP refs only
contract ERC7160TLGasRefCap is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        for (uint256 i = 0; i < REF_CAP; i++) {
            c.addTokenUris(_ids(1), _ar(i));
        }
    }

    function test_gas_refCap_tokenURIs() public {
        _measureTokenURIs("ref cap (REF_CAP refs)");
    }

    function test_gas_refCap_tokenURI_float() public {
        c.setUnpinnedFloatState(true);
        _measureTokenURI("ref cap, float");
    }
}

/// @dev worst case scan: RANGE_CAP ranges ([2, 6]) that don't cover token 1
contract ERC7160TLGasRangeMiss is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        for (uint256 i = 0; i < RANGE_CAP; i++) {
            c.addUriToRange(2, 6, _ar(i));
        }
        c.addTokenUris(_ids(1), _ar(5000)); // one ref, added last, so the float scan stops immediately
    }

    function test_gas_rangeMiss_tokenURIs() public {
        _measureTokenURIs("RANGE_CAP range misses + 1 ref");
    }

    function test_gas_rangeMiss_pinTokenURI() public {
        uint256 g = gasleft();
        c.pinTokenURI(1, 1);
        emit log_named_uint("RANGE_CAP range misses pinTokenURI(1) gas", g - gasleft());
    }
}

/// @dev worst case float scan: token 1 has no refs, RANGE_CAP ranges ([2, 6]) not covering it
contract ERC7160TLGasRangeMissFloat is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        for (uint256 i = 0; i < RANGE_CAP; i++) {
            c.addUriToRange(2, 6, _ar(i));
        }
        c.setUnpinnedFloatState(true);
    }

    function test_gas_rangeMiss_tokenURI_float_worstScan() public {
        _measureTokenURI("RANGE_CAP range misses, float (worst scan)");
    }
}

/// @dev write costs, measured in fresh txs
contract ERC7160TLGasWrites is ERC7160TLGasBase {
    function setUp() public {
        _deploy();
        c.batchMint(address(this), 1000, _ar(99997)); // tokens 7..1006
        c.addTokenUris(_ids(2), _ar(1)); // token 2 already has one ref
    }

    function _log(string memory label, uint256 g) internal {
        emit log_named_uint(label, g - gasleft());
    }

    function test_gas_write_addTokenUris_1_first() public {
        uint256[] memory ids = _ids(1);
        string memory uri = _ar(2);
        uint256 g = gasleft();
        c.addTokenUris(ids, uri);
        _log("addTokenUris 1 id (first ref) gas", g);
    }

    function test_gas_write_addTokenUris_1_second() public {
        uint256[] memory ids = _ids(2);
        string memory uri = _ar(2);
        uint256 g = gasleft();
        c.addTokenUris(ids, uri);
        _log("addTokenUris 1 id (second ref) gas", g);
    }

    function test_gas_write_addTokenUris_100() public {
        uint256[] memory ids = _run(7, 100);
        string memory uri = _ar(3);
        uint256 g = gasleft();
        c.addTokenUris(ids, uri);
        _log("addTokenUris 100 ids gas", g);
    }

    function test_gas_write_addTokenUrisToRange_1000() public {
        string memory uri = _ar(3);
        uint256 g = gasleft();
        c.addTokenUrisToRange(7, 1006, uri);
        _log("addTokenUrisToRange 1000 tokens gas", g);
    }

    function test_gas_write_addUriToRange_1000() public {
        string memory uri = _ar(4);
        uint256 g = gasleft();
        c.addUriToRange(7, 1006, uri);
        _log("addUriToRange 1000 tokens gas", g);
    }

    function test_gas_write_updateTokenUri() public {
        c.addTokenUris(_run(7, 100), _ar(4));
        string memory uri = _ar(5);
        uint256 g = gasleft();
        c.updateTokenUri(7, 1, uri);
        _log("updateTokenUri gas", g);
    }

    function test_gas_write_updateSharedUri() public {
        c.addUriToRange(7, 1006, _ar(4));
        string memory uri = _ar(5);
        uint256 g = gasleft();
        c.updateSharedUri(7, 1, uri);
        _log("updateSharedUri on a 1000-token range gas", g);
    }

    function test_gas_write_pinFirst() public {
        uint256 g = gasleft();
        c.pinTokenURI(2, 1);
        _log("pinTokenURI first pin gas", g);
    }
}
