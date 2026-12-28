// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";

/// @notice Gas of the ERC-7160 functions with Arweave-length uris (ar:// + 43 char tx id)
/// @dev State is built in setUp so each measured call runs in a fresh tx with cold storage. Numbers are logged.
contract ERC7160TLGasTest is Test {
    string constant URI = "ar://aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789-_00001";

    ERC7160TL c;

    function setUp() public {
        c = new ERC7160TL(false);
        address[] memory admins = new address[](0);
        c.initialize("Gas", "GAS", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
        c.mint(address(this), URI); // token 1
        c.batchMint(address(this), 1000, URI); // tokens 2..1001
        uint256[] memory ids = new uint256[](1);
        ids[0] = 502;
        c.addTokenUris(ids, URI);
        // Separate calls use distinct storage slots, even with identical folder strings.
        ids[0] = 1001;
        uint256 limit = c.MAX_ADDITIONAL_URIS();
        for (uint256 i = 0; i < limit; ++i) {
            c.addTokenUris(ids, URI);
        }
    }

    function _log(string memory label, uint256 g) internal {
        emit log_named_uint(label, g - gasleft());
    }

    function _scattered(uint256 n) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            ids[i] = 2 + 3 * i;
        }
    }

    function test_gas_addTokenUris_3() public {
        uint256[] memory ids = _scattered(3);
        uint256 g = gasleft();
        c.addTokenUris(ids, URI);
        _log("addTokenUris 3 tokens gas", g);
    }

    function test_gas_addTokenUris_100() public {
        uint256[] memory ids = _scattered(100);
        uint256 g = gasleft();
        c.addTokenUris(ids, URI);
        _log("addTokenUris 100 tokens gas", g);
    }

    function test_gas_updateTokenUri() public {
        uint256 g = gasleft();
        c.updateTokenUri(502, 1, URI);
        _log("updateTokenUri gas", g);
    }

    function test_gas_updateBaseUri_batchMint() public {
        uint256 g = gasleft();
        c.updateBaseUri(0, "ar://xBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789-_00002");
        _log("updateBaseUri 1000 tokens gas", g);
    }

    /// @dev pinning costs the same no matter how many uris a token has
    function test_gas_pinTokenURI() public {
        uint256 g = gasleft();
        c.pinTokenURI(502, 1);
        _log("pinTokenURI with 1 added uri gas", g);
    }

    function test_gas_pinTokenURI_atLimit() public {
        uint256 limit = c.MAX_ADDITIONAL_URIS();
        uint256 g = gasleft();
        c.pinTokenURI(1001, limit);
        _log("pinTokenURI at the addition limit gas", g);
    }

    function test_gas_tokenURI_float_atLimit() public {
        c.setUnpinnedFloatState(true);
        uint256 g = gasleft();
        c.tokenURI(1001);
        _log("tokenURI at the addition limit, float gas", g);
    }

    /// @dev Reading 512 unmodified entries costs about 6.14M gas. A cold override lookup
    ///      on every entry would add over 1M gas.
    function test_gas_tokenURIs_atLimit() public {
        uint256 g = gasleft();
        (, string[] memory uris,) = c.tokenURIs(1001);
        uint256 used = g - gasleft();
        emit log_named_uint("tokenURIs at the addition limit gas", used);
        assertEq(uris.length, c.MAX_ADDITIONAL_URIS() + 1);
        assertLt(used, 7_000_000);
    }
}
