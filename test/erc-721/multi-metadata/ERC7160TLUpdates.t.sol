// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";
import {ERC7160TLEditions} from "src/erc-721/multi-metadata/ERC7160TLEditions.sol";
import {ERC7160TLBase} from "src/erc-721/multi-metadata/ERC7160TLBase.sol";
import {OwnableAccessControlUpgradeable} from "src/lib/OwnableAccessControlUpgradeable.sol";

/// @notice Tests for ERC-7160 metadata updates (#66)
contract ERC7160TLUpdatesTest is Test {
    ERC7160TLBase perToken;
    ERC7160TLBase editions;

    event MetadataUpdate(uint256 tokenId);
    event BatchMetadataUpdate(uint256 startTokenId, uint256 toTokenId);

    function _init(ERC7160TLBase c) internal {
        address[] memory admins = new address[](0);
        c.initialize("Test7160", "T7160", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
    }

    function setUp() public {
        perToken = new ERC7160TL(false);
        editions = new ERC7160TLEditions(false);
        _init(perToken);
        _init(editions);
    }

    function _uris(ERC7160TLBase c, uint256 tokenId) internal view returns (string[] memory uris) {
        (, uris,) = c.tokenURIs(tokenId);
    }

    /////////////////////////////////////////////////////////////////////
    // per-token mode
    /////////////////////////////////////////////////////////////////////

    function _setupPerToken() internal {
        perToken.mint(address(this), "uri1"); // 1
        perToken.batchMint(address(this), 2, "batch"); // 2, 3
        uint256[] memory ids = new uint256[](3);
        ids[0] = 1;
        ids[1] = 2;
        ids[2] = 3;
        perToken.addTokenUris(ids, "added");
    }

    function test_perToken_updateAddedUri_onlyThatToken() public {
        _setupPerToken();
        vm.expectEmit(true, true, true, true);
        emit MetadataUpdate(2);
        perToken.updateTokenUri(2, 1, "fixed");

        assertEq(_uris(perToken, 2)[1], "fixed");
        assertEq(_uris(perToken, 1)[1], "added/0");
        assertEq(_uris(perToken, 3)[1], "added/2");
        assertEq(_uris(perToken, 2)[0], "batch/0");
    }

    function test_perToken_updateMintedUri() public {
        _setupPerToken();
        perToken.updateTokenUri(1, 0, "newMint1");
        perToken.updateTokenUri(3, 0, "newMint3"); // batch minted token
        assertEq(perToken.tokenURI(1), "newMint1");
        assertEq(perToken.tokenURI(3), "newMint3");
        assertEq(perToken.tokenURI(2), "batch/0");
    }

    function test_perToken_updateKeepsPinAndFloat() public {
        _setupPerToken();
        perToken.pinTokenURI(1, 1);
        perToken.updateTokenUri(1, 1, "pinnedFix");
        assertEq(perToken.tokenURI(1), "pinnedFix");
        (uint256 index,, bool pinned) = perToken.tokenURIs(1);
        assertEq(index, 1);
        assertTrue(pinned);

        perToken.setUnpinnedFloatState(true);
        perToken.updateTokenUri(3, 1, "floatFix");
        assertEq(perToken.tokenURI(3), "floatFix");
    }

    function test_perToken_addAfterUpdate() public {
        _setupPerToken();
        perToken.updateTokenUri(1, 1, "fixed");
        uint256[] memory ids = new uint256[](1);
        ids[0] = 1;
        perToken.addTokenUris(ids, "more");
        string[] memory uris = _uris(perToken, 1);
        assertEq(uris.length, 3);
        assertEq(uris[0], "uri1");
        assertEq(uris[1], "fixed");
        assertEq(uris[2], "more/0");
        // update again at the same index
        perToken.updateTokenUri(1, 1, "fixed2");
        assertEq(_uris(perToken, 1)[1], "fixed2");
    }

    function test_perToken_update_errors() public {
        _setupPerToken();
        vm.expectRevert(ERC7160TLBase.InvalidTokenURIIndex.selector);
        perToken.updateTokenUri(1, 2, "x");
        vm.expectRevert(ERC7160TLBase.TokenDoesntExist.selector);
        perToken.updateTokenUri(4, 0, "x");
        vm.expectRevert(ERC7160TLBase.EmptyTokenURI.selector);
        perToken.updateTokenUri(1, 0, "");
    }

    function test_perToken_update_fuzz(uint8 numAdds, uint8 index, string memory newUri) public {
        vm.assume(bytes(newUri).length > 0);
        numAdds = uint8(bound(numAdds, 0, 10));
        perToken.mint(address(this), "uri1");
        uint256[] memory ids = new uint256[](1);
        ids[0] = 1;
        for (uint256 i = 0; i < numAdds; i++) {
            perToken.addTokenUris(ids, "added");
        }
        if (index > numAdds) {
            vm.expectRevert(ERC7160TLBase.InvalidTokenURIIndex.selector);
            perToken.updateTokenUri(1, index, newUri);
        } else {
            perToken.updateTokenUri(1, index, newUri);
            string[] memory uris = _uris(perToken, 1);
            assertEq(uris.length, uint256(numAdds) + 1);
            assertEq(uris[index], newUri);
        }
    }

    function test_update_accessControl(address user) public {
        vm.assume(user != address(this) && user != address(0));
        _setupPerToken();
        address[] memory users = new address[](1);
        users[0] = user;
        bytes memory err =
            abi.encodeWithSelector(OwnableAccessControlUpgradeable.NotRoleOrOwner.selector, perToken.ADMIN_ROLE());

        // random user
        vm.prank(user);
        vm.expectRevert(err);
        perToken.updateTokenUri(1, 0, "x");

        // approved mint contracts can add but not update
        perToken.setApprovedMintContracts(users, true);
        vm.prank(user);
        vm.expectRevert(err);
        perToken.updateTokenUri(1, 0, "x");

        // token owner can't update
        perToken.transferFrom(address(this), user, 1);
        perToken.setApprovedMintContracts(users, false);
        vm.prank(user);
        vm.expectRevert(err);
        perToken.updateTokenUri(1, 0, "x");

        // admin can
        perToken.setRole(perToken.ADMIN_ROLE(), users, true);
        vm.prank(user);
        perToken.updateTokenUri(1, 0, "adminFix");
        assertEq(perToken.tokenURI(1), "adminFix");
    }

    /////////////////////////////////////////////////////////////////////
    // editions mode
    /////////////////////////////////////////////////////////////////////

    function test_editions_updateSharedUri() public {
        string[] memory shared = new string[](2);
        shared[0] = "a";
        shared[1] = "b";
        editions.addTokenUris(shared);
        editions.mint(address(this), "");
        editions.batchMint(address(this), 2, "");

        editions.pinTokenURI(2, 1);
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 3);
        editions.updateTokenUri(12345, 1, "B"); // token id is ignored in editions mode

        assertEq(editions.tokenURI(2), "B");
        assertEq(editions.tokenURI(1), "a");
        for (uint256 id = 1; id <= 3; id++) {
            assertEq(_uris(editions, id)[1], "B");
        }
    }

    function test_editions_update_beforeMint_noEvent() public {
        string[] memory shared = new string[](1);
        shared[0] = "a";
        editions.addTokenUris(shared);
        vm.recordLogs();
        editions.updateTokenUri(0, 0, "A");
        assertEq(vm.getRecordedLogs().length, 0);
        editions.mint(address(this), "");
        assertEq(editions.tokenURI(1), "A");
    }

    function test_editions_update_errors() public {
        vm.expectRevert(ERC7160TLBase.InvalidTokenURIIndex.selector);
        editions.updateTokenUri(0, 0, "A");
        string[] memory shared = new string[](1);
        shared[0] = "a";
        editions.addTokenUris(shared);
        vm.expectRevert(ERC7160TLBase.InvalidTokenURIIndex.selector);
        editions.updateTokenUri(0, 1, "A");
        vm.expectRevert(ERC7160TLBase.EmptyTokenURI.selector);
        editions.updateTokenUri(0, 0, "");
    }
}
