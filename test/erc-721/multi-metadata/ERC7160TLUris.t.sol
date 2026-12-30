// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";
import {ISharedMetadata} from "src/erc-721/multi-metadata/ISharedMetadata.sol";
import {OwnableAccessControlUpgradeable} from "src/lib/OwnableAccessControlUpgradeable.sol";

/// @notice Ordered folder additions, per-token limits and individual URI corrections.
contract ERC7160TLUrisTest is Test {
    using Strings for uint256;

    ERC7160TL c;
    address constant MINTER = address(0xA11CE);
    address constant ADMIN = address(0xAD);
    address constant COLLECTOR = address(0xC0);

    event MetadataUpdate(uint256 tokenId);
    event BatchMetadataUpdate(uint256 fromTokenId, uint256 toTokenId);
    event TokenUriPinned(uint256 indexed tokenId, uint256 indexed index);

    function setUp() public {
        c = new ERC7160TL(false);
        address[] memory admins = new address[](1);
        admins[0] = ADMIN;
        c.initialize("Test7160", "T7160", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
        address[] memory minters = new address[](1);
        minters[0] = MINTER;
        c.setApprovedMintContracts(minters, true);
        // tokens 1..24: 1 and 2 minted with their own uri, 3..24 batch minted
        c.mint(COLLECTOR, "mint1");
        c.mint(COLLECTOR, "mint2");
        vm.expectEmit(address(c));
        emit ISharedMetadata.BaseUriAdded(0, "batch");
        c.batchMint(COLLECTOR, 22, "batch");
    }

    /////////////////////////////////////////////////////////////////////
    // helpers
    /////////////////////////////////////////////////////////////////////

    function _ids(uint256 a) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }

    function _ids(uint256 a, uint256 b) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](2);
        ids[0] = a;
        ids[1] = b;
    }

    function _ids(uint256 a, uint256 b, uint256 d) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](3);
        ids[0] = a;
        ids[1] = b;
        ids[2] = d;
    }

    /// @dev n consecutive ids starting at `from`
    function _run(uint256 from, uint256 n) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            ids[i] = from + i;
        }
    }

    function _f(string memory base, uint256 i) internal pure returns (string memory) {
        return string(abi.encodePacked(base, "/", i.toString()));
    }

    function _mintUri(uint256 tokenId) internal pure returns (string memory) {
        if (tokenId == 1) return "mint1";
        if (tokenId == 2) return "mint2";
        return _f("batch", tokenId - 3);
    }

    function _uris(uint256 tokenId) internal view returns (string[] memory uris) {
        (, uris,) = c.tokenURIs(tokenId);
    }

    function _assertUris(uint256 tokenId, string[] memory expected) internal view {
        string[] memory got = _uris(tokenId);
        assertEq(got.length, expected.length, "length");
        for (uint256 i = 0; i < got.length; i++) {
            assertEq(got[i], expected[i]);
        }
    }

    function _list(string memory a) internal pure returns (string[] memory s) {
        s = new string[](1);
        s[0] = a;
    }

    function _list(string memory a, string memory b) internal pure returns (string[] memory s) {
        s = new string[](2);
        s[0] = a;
        s[1] = b;
    }

    function _list(string memory a, string memory b, string memory d) internal pure returns (string[] memory s) {
        s = new string[](3);
        s[0] = a;
        s[1] = b;
        s[2] = d;
    }

    function _list(string memory a, string memory b, string memory d, string memory e)
        internal
        pure
        returns (string[] memory s)
    {
        s = new string[](4);
        s[0] = a;
        s[1] = b;
        s[2] = d;
        s[3] = e;
    }

    /////////////////////////////////////////////////////////////////////
    // addTokenUris
    /////////////////////////////////////////////////////////////////////

    /// @dev one MetadataUpdate per token, whether or not the ids are consecutive
    function test_addTokenUris() public {
        uint256[] memory ids = _ids(5, 3, 8);
        for (uint256 i = 0; i < ids.length; i++) {
            vm.expectEmit(true, true, true, true, address(c));
            emit MetadataUpdate(ids[i]);
        }
        c.addTokenUris(ids, "f");
        ids = _run(10, 6);
        for (uint256 i = 0; i < ids.length; i++) {
            vm.expectEmit(true, true, true, true, address(c));
            emit MetadataUpdate(ids[i]);
        }
        c.addTokenUris(ids, "g");
        _assertUris(5, _list(_mintUri(5), "f/0"));
        _assertUris(3, _list(_mintUri(3), "f/1"));
        _assertUris(8, _list(_mintUri(8), "f/2"));
        _assertUris(4, _list(_mintUri(4)));
        for (uint256 i = 0; i < ids.length; i++) {
            _assertUris(ids[i], _list(_mintUri(ids[i]), _f("g", i)));
        }
    }

    function test_addTokenUris_repeatedId() public {
        uint256[] memory ids = _ids(2, 3, 2);
        for (uint256 i = 0; i < ids.length; i++) {
            vm.expectEmit(true, true, true, true, address(c));
            emit MetadataUpdate(ids[i]);
        }
        c.addTokenUris(ids, "f");
        c.addTokenUris(_ids(2), "g");
        _assertUris(2, _list("mint2", "f/0", "f/2", "g/0"));
        _assertUris(3, _list(_mintUri(3), "f/1"));
    }

    function test_addTokenUris_limit() public {
        uint256 limit = c.MAX_ADDITIONAL_URIS();
        assertEq(limit, 512);
        uint256[] memory ids = new uint256[](limit - 1);
        for (uint256 i = 0; i < ids.length; i++) {
            ids[i] = 1;
        }
        c.addTokenUris(ids, "a");

        // Both the first occurrence and the unrelated token must roll back.
        bytes memory full = abi.encodeWithSelector(ERC7160TL.MaxAdditionalUrisReached.selector, 1);
        vm.expectRevert(full);
        c.addTokenUris(_ids(1, 2, 1), "b");
        _assertUris(2, _list("mint2"));
        assertEq(_uris(1).length, limit);

        // The reverted addition did not consume a folder ID.
        vm.expectEmit(address(c));
        emit ISharedMetadata.BaseUriAdded(2, "last");
        vm.expectEmit(true, true, true, true, address(c));
        emit MetadataUpdate(1);
        c.addTokenUris(_ids(1), "last");
        vm.expectRevert(full);
        c.addTokenUris(_ids(1), "extra");
        c.addTokenUris(_ids(2), "other");
        _assertUris(2, _list("mint2", "other/0"));

        vm.expectEmit(true, true, true, true, address(c));
        emit TokenUriPinned(1, limit);
        vm.prank(COLLECTOR);
        c.pinTokenURI(1, limit);
        assertEq(c.tokenURI(1), "last/0");
        _updateOne(1, 0, "corrected mint");
        _updateOne(1, limit, "corrected last");
        (uint256 index, string[] memory uris, bool pinned) = c.tokenURIs(1);
        assertTrue(pinned);
        assertEq(index, limit);
        assertEq(uris.length, limit + 1);
        assertEq(uris[0], "corrected mint");
        assertEq(uris[limit - 1], _f("a", limit - 2));
        assertEq(uris[limit], "corrected last");
        assertEq(c.tokenURI(1), uris[index]);
        _updateFolder(2, "last replacement", 24);
        assertEq(c.tokenURI(1), "corrected last");
        _updateOne(1, limit, "edited again");
        assertEq(c.tokenURI(1), "edited again");
        vm.expectRevert(full);
        c.addTokenUris(_ids(1), "still full");
    }

    function test_addTokenUris_errors(uint256 badId) public {
        vm.assume(badId == 0 || badId > 24);
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addTokenUris(_ids(1), "");
        vm.expectRevert(ERC7160TL.NoTokensSpecified.selector);
        c.addTokenUris(new uint256[](0), "f");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(_ids(1, badId), "f");
        // same as 4.1.2: burned ids revert
        vm.prank(COLLECTOR);
        c.burn(4);
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(_ids(3, 4), "f");
        assertEq(_uris(3).length, 1);
    }

    /////////////////////////////////////////////////////////////////////
    // updateTokenUri: one token
    /////////////////////////////////////////////////////////////////////

    /// @dev updates `tokenId` at `index` and checks for exactly one MetadataUpdate event
    function _updateOne(uint256 tokenId, uint256 index, string memory uri) internal {
        vm.expectEmit(true, true, true, true, address(c));
        emit MetadataUpdate(tokenId);
        vm.recordLogs();
        c.updateTokenUri(tokenId, index, uri);
        assertEq(vm.getRecordedLogs().length, 1);
    }

    function test_updateTokenUri_onlyThatEntry() public {
        c.addTokenUris(_ids(4, 3, 4), "ids");
        _updateOne(4, 0, "new mint");
        _updateOne(4, 2, "new entry");
        _assertUris(4, _list("new mint", "ids/0", "new entry"));
        _assertUris(3, _list(_mintUri(3), "ids/1"));

        _updateOne(4, 2, "another correction with a longer URI");
        _updateOne(3, 1, "fixed");
        _assertUris(4, _list("new mint", "ids/0", "another correction with a longer URI"));
        _assertUris(3, _list(_mintUri(3), "fixed"));
        assertEq(c.tokenURI(4), "new mint");
    }

    function test_updateTokenUri_pinAndFloatSeeIt() public {
        c.addTokenUris(_ids(3, 4), "same");
        vm.prank(COLLECTOR);
        c.pinTokenURI(3, 1);
        c.setUnpinnedFloatState(true);
        c.updateTokenUri(3, 1, "fixed3");
        c.updateTokenUri(4, 1, "fixed4");
        assertEq(c.tokenURI(3), "fixed3"); // pinned
        assertEq(c.tokenURI(4), "fixed4"); // floating
    }

    function test_update_errors(address user) public {
        vm.assume(user != address(this) && user != ADMIN);
        c.addTokenUris(_ids(3), "u");
        bytes memory notAllowed =
            abi.encodeWithSelector(OwnableAccessControlUpgradeable.NotRoleOrOwner.selector, c.ADMIN_ROLE());

        address[2] memory callers = [user, MINTER];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.startPrank(callers[i]);
            vm.expectRevert(notAllowed);
            c.updateTokenUri(3, 0, "x");
            vm.expectRevert(notAllowed);
            c.updateTokenUri(3, 1, "x");
            vm.expectRevert(notAllowed);
            c.updateBaseUri(1, "x");
            vm.stopPrank();
        }
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateTokenUri(3, 0, "");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateTokenUri(3, 1, "");
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.updateTokenUri(3, 2, "x");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.updateTokenUri(25, 0, "x");

        vm.startPrank(ADMIN);
        _updateOne(3, 0, "admin mint");
        _updateOne(3, 1, "admin");
        vm.stopPrank();
        _assertUris(3, _list("admin mint", "admin"));

        vm.prank(COLLECTOR);
        c.burn(3);
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.updateTokenUri(3, 1, "x");
    }

    /////////////////////////////////////////////////////////////////////
    // Shared folders and individual overrides
    /////////////////////////////////////////////////////////////////////

    function _updateFolder(uint256 folder, string memory uri, uint256 lastId) internal {
        vm.expectEmit(address(c));
        emit ISharedMetadata.BaseUriUpdated(folder, uri);
        vm.expectEmit(address(c));
        emit BatchMetadataUpdate(1, lastId);
        c.updateBaseUri(folder, uri);
    }

    function test_sharedFolder_repeatedIdsAndSeparateCalls() public {
        vm.expectEmit(address(c));
        emit ISharedMetadata.BaseUriAdded(1, "same");
        vm.prank(MINTER);
        c.addTokenUris(_ids(4, 3, 4), "same");
        vm.expectEmit(address(c));
        emit ISharedMetadata.BaseUriAdded(2, "same");
        c.addTokenUris(_ids(3), "same");
        vm.prank(COLLECTOR);
        c.pinTokenURI(4, 2);
        c.setUnpinnedFloatState(true);

        _updateOne(4, 2, "custom");
        vm.startPrank(ADMIN);
        _updateFolder(1, "corrected", 24);
        _assertUris(4, _list("batch/1", "corrected/0", "custom"));
        _assertUris(3, _list("batch/0", "corrected/1", "same/0"));
        assertEq(c.tokenURI(4), "custom");
        assertEq(c.tokenURI(3), "same/0");

        // Even matching the current folder path exactly keeps the entry independent.
        _updateOne(4, 2, "corrected/2");
        vm.stopPrank();
        _updateFolder(1, "latest", 24);
        _assertUris(4, _list("batch/1", "latest/0", "corrected/2"));
        assertEq(c.tokenURI(4), "corrected/2");
        (uint256 index,, bool pinned) = c.tokenURIs(4);
        assertTrue(pinned);
        assertEq(index, 2);
        _updateFolder(2, "second", 24);
        assertEq(c.tokenURI(3), "second/0");
    }

    function test_sharedFolder_mintAndAirdropAfterBurn() public {
        address[] memory recipients = new address[](2);
        recipients[0] = COLLECTOR;
        recipients[1] = ADMIN;
        vm.expectEmit(address(c));
        emit ISharedMetadata.BaseUriAdded(1, "batch");
        c.airdrop(recipients, "batch");
        vm.prank(COLLECTOR);
        c.burn(3);

        _updateOne(4, 0, "custom batch");
        _updateOne(26, 0, "custom airdrop");
        _updateFolder(0, "new batch", 26);
        _updateFolder(1, "new airdrop", 26);
        assertEq(c.tokenURI(4), "custom batch");
        assertEq(c.tokenURI(24), "new batch/21");
        assertEq(c.tokenURI(25), "new airdrop/0");
        assertEq(c.tokenURI(26), "custom airdrop");
        _updateOne(4, 0, "revised batch");
        _updateOne(26, 0, "revised airdrop");
        assertEq(c.tokenURI(4), "revised batch");
        assertEq(c.tokenURI(26), "revised airdrop");
        assertEq(c.ownerOf(4), COLLECTOR);
        assertEq(c.ownerOf(26), ADMIN);
    }

    function test_updateTokenUri_emptyUriCannotRemoveOverride() public {
        c.addTokenUris(_ids(4), "folder");
        _updateOne(4, 0, "custom mint");
        _updateOne(4, 1, "custom addition");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateTokenUri(4, 0, "");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateTokenUri(4, 1, "");
        _updateFolder(0, "new batch", 24);
        _updateFolder(1, "new folder", 24);
        _assertUris(4, _list("custom mint", "custom addition"));
    }

    function testFuzz_singleMintBetweenBatches_replacesUriInPlace(string calldata uri) public {
        vm.assume(bytes(uri).length != 0);
        vm.prank(MINTER);
        c.externalMint(COLLECTOR, "original");
        c.batchMint(COLLECTOR, 2, "another batch");
        _updateOne(25, 0, "first edit");
        _updateOne(25, 0, uri);
        assertEq(c.tokenURI(25), uri);
        _assertUris(25, _list(uri));
        assertEq(c.tokenURI(24), "batch/21");
        assertEq(c.tokenURI(26), "another batch/0");
    }

    function testFuzz_sharedFolder_overrideSurvivesFolderUpdate(uint256 seed, string calldata replacement) public {
        vm.assume(bytes(replacement).length != 0);
        uint256 id = bound(seed, 1, 24);
        c.addTokenUris(_ids(id, id), "folder");
        uint256 index = bound(seed, 1, 2);
        _updateOne(id, index, "first");
        _updateOne(id, index, replacement);
        _updateFolder(1, "changed", 24);
        string[] memory expected = _list(_mintUri(id), "changed/0", "changed/1");
        expected[index] = replacement;
        _assertUris(id, expected);
    }

    function testFuzz_sharedFolder_errors(uint256 invalid) public {
        invalid = bound(invalid, 2, type(uint256).max);
        c.addTokenUris(_ids(1), "folder");
        vm.expectRevert(ERC7160TL.InvalidBaseUriIndex.selector);
        c.updateBaseUri(invalid, "x");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateBaseUri(1, "");
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.updateTokenUri(1, invalid, "x");
        _assertUris(1, _list("mint1", "folder/0"));
    }

    /////////////////////////////////////////////////////////////////////
    // pins and float
    /////////////////////////////////////////////////////////////////////

    function test_pin_staysOnEntry_asMoreAreAdded() public {
        c.addTokenUris(_ids(4, 3), "first");
        c.addTokenUris(_ids(3), "ref");

        vm.prank(COLLECTOR);
        vm.expectEmit(true, true, true, true, address(c));
        emit TokenUriPinned(3, 1);
        c.pinTokenURI(3, 1);
        assertEq(c.tokenURI(3), "first/1");

        c.addTokenUris(_ids(3, 3), "later");
        c.addTokenUris(_ids(4, 3), "later2");
        (uint256 index, string[] memory uris, bool pinned) = c.tokenURIs(3);
        assertTrue(pinned);
        assertEq(index, 1);
        assertEq(uris[index], "first/1");
        assertEq(c.tokenURI(3), "first/1");

        vm.prank(COLLECTOR);
        c.pinTokenURI(3, 2);
        assertEq(c.tokenURI(3), "ref/0");
        vm.prank(COLLECTOR);
        c.pinTokenURI(3, 0);
        assertEq(c.tokenURI(3), _mintUri(3));
    }

    function testFuzz_pin_invalidIndex(uint256 index) public {
        c.addTokenUris(_ids(4, 3), "first");
        c.addTokenUris(_ids(5, 9), "other"); // doesn't cover 3
        index = bound(index, 2, type(uint256).max);
        vm.prank(COLLECTOR);
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.pinTokenURI(3, index);
    }

    function test_float_picksLatest() public {
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(3), _mintUri(3)); // nothing added

        c.addTokenUris(_ids(3), "ids");
        assertEq(c.tokenURI(3), "ids/0");
        c.addTokenUris(_ids(4, 3), "first");
        assertEq(c.tokenURI(3), "first/1");
        c.addTokenUris(_ids(5, 9), "miss");
        assertEq(c.tokenURI(3), "first/1");
        c.addTokenUris(_ids(3, 3, 3), "folder");
        assertEq(c.tokenURI(3), "folder/2");

        c.setUnpinnedFloatState(false);
        assertEq(c.tokenURI(3), _mintUri(3));
    }

    /////////////////////////////////////////////////////////////////////
    // model check: random adds and updates against a reference model
    /////////////////////////////////////////////////////////////////////

    uint256 constant N = 24; // tokens 1..24 from setUp

    // Keep fully resolved strings so the model is independent of the contract's folder references.
    mapping(uint256 => string[]) internal _expected;

    function testFuzz_model(uint256 seed) public {
        for (uint256 id = 1; id <= N; id++) {
            _expected[id].push(_mintUri(id));
        }
        for (uint256 op = 0; op < 14; op++) {
            uint256 r = uint256(keccak256(abi.encode(seed, op)));
            string memory uri = string.concat("u", op.toString());
            if (r % 3 == 0) {
                uint256 id = 1 + ((r >> 8) % N);
                uint256 index = (r >> 16) % _expected[id].length;
                _updateOne(id, index, uri);
                _expected[id][index] = uri;
            } else {
                uint256[] memory ids = new uint256[](1 + ((r >> 8) % 8));
                for (uint256 i = 0; i < ids.length; i++) {
                    ids[i] = 1 + (uint256(keccak256(abi.encode(r, i))) % N);
                    _expected[ids[i]].push(_f(uri, i));
                    vm.expectEmit(true, true, true, true, address(c));
                    emit MetadataUpdate(ids[i]);
                }
                c.addTokenUris(ids, uri);
            }
        }

        c.setUnpinnedFloatState(true);
        for (uint256 tokenId = 1; tokenId <= N; tokenId++) {
            string[] memory expected = _expected[tokenId];
            _assertUris(tokenId, expected);
            // float shows the last added uri
            assertEq(c.tokenURI(tokenId), expected[expected.length - 1]);
            // every index pins to the same uri tokenURIs shows, and nothing past the end can be pinned
            for (uint256 i = 0; i < expected.length; i++) {
                vm.prank(COLLECTOR);
                c.pinTokenURI(tokenId, i);
                assertEq(c.tokenURI(tokenId), expected[i]);
                (uint256 index,, bool pinned) = c.tokenURIs(tokenId);
                assertEq(index, i);
                assertTrue(pinned);
            }
            vm.prank(COLLECTOR);
            vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
            c.pinTokenURI(tokenId, expected.length);
        }
    }
}
