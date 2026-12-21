// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";
import {IERC7160TL} from "src/erc-721/multi-metadata/IERC7160TL.sol";
import {OwnableAccessControlUpgradeable} from "src/lib/OwnableAccessControlUpgradeable.sol";

/// @notice Tests for the v4.2.0 ERC-7160 metadata model: addTokenUris (same as 4.1.2, one ref per token) and the range
///         functions addTokenUrisToRange and addUriToRange (one entry per range), merged in the order added, with
///         stable pins. Uris can be updated for one token (updateTokenUri) or for every token of an add call
///         (updateSharedUri), and looked up with getTokenUriInfo and getUriRanges (#66)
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
        assertEq(c.getUriRanges().length, 0);
    }

    function test_addTokenUris_repeatedId() public {
        c.addTokenUris(_ids(2, 2, 2), "f");
        _assertUris(2, _list("mint2", "f/0", "f/1", "f/2"));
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

    function test_addTokenUris_cap() public {
        uint256 max = c.MAX_TOKEN_URIS();
        for (uint256 i = 0; i < max; i++) {
            c.addTokenUris(_ids(1), "u");
        }
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(_ids(2, 1), "f");
        assertEq(_uris(2).length, 1);
        // ranges don't count toward the per-token cap
        c.addUriToRange(1, 2, "range");
        assertEq(_uris(1).length, max + 2);
    }

    /////////////////////////////////////////////////////////////////////
    // addTokenUrisToRange and addUriToRange
    /////////////////////////////////////////////////////////////////////

    function testFuzz_ranges(uint256 from, uint256 to) public {
        from = bound(from, 1, 24);
        to = bound(to, from, 24);
        vm.expectEmit(true, true, true, true, address(c));
        emit BatchMetadataUpdate(from, to);
        c.addTokenUrisToRange(from, to, "f");
        vm.expectEmit(true, true, true, true, address(c));
        emit BatchMetadataUpdate(from, to);
        vm.recordLogs();
        c.addUriToRange(from, to, "same");
        assertEq(vm.getRecordedLogs().length, 1);
        for (uint256 id = 1; id <= 24; id++) {
            if (id < from || id > to) _assertUris(id, _list(_mintUri(id)));
            else _assertUris(id, _list(_mintUri(id), _f("f", id - from), "same"));
        }
    }

    /// @dev the range function gives the same uris as addTokenUris with the same consecutive ids
    function test_addTokenUrisToRange_matchesAddTokenUris() public {
        c.addTokenUris(_run(3, 12), "f");
        c.addTokenUrisToRange(3, 14, "f");
        for (uint256 id = 3; id <= 14; id++) {
            string[] memory uris = _uris(id);
            assertEq(uris[1], uris[2]);
        }
    }

    function test_ranges_onlyExistingTokens() public {
        c.addUriToRange(1, 24, "same");
        c.mint(COLLECTOR, "mint25");
        _assertUris(24, _list(_mintUri(24), "same"));
        _assertUris(25, _list("mint25"));
    }

    function test_ranges_burnedIdsAllowed() public {
        vm.prank(COLLECTOR);
        c.burn(4);
        c.addTokenUrisToRange(3, 5, "f");
        _assertUris(3, _list(_mintUri(3), "f/0"));
        _assertUris(5, _list(_mintUri(5), "f/2"));
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.tokenURIs(4);
    }

    function test_ranges_errors(uint256 badId) public {
        badId = bound(badId, 25, type(uint256).max);
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addTokenUrisToRange(1, 2, "");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addUriToRange(1, 2, "");
        vm.expectRevert(ERC7160TL.NoTokensSpecified.selector);
        c.addTokenUrisToRange(3, 2, "f");
        vm.expectRevert(ERC7160TL.NoTokensSpecified.selector);
        c.addUriToRange(badId, 24, "u");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUrisToRange(0, 2, "f");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUrisToRange(24, badId, "f");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addUriToRange(badId, badId, "u");
    }

    function test_ranges_cap() public {
        uint256 max = c.MAX_URI_RANGES();
        for (uint256 i = 0; i < max; i++) {
            c.addUriToRange(20, 24, "r");
        }
        vm.expectRevert(ERC7160TL.TooManyURIRanges.selector);
        c.addUriToRange(3, 7, "u");
        vm.expectRevert(ERC7160TL.TooManyURIRanges.selector);
        c.addTokenUrisToRange(3, 7, "u");
        // addTokenUris still works
        c.addTokenUris(_run(3, 5), "f");
        _assertUris(7, _list(_mintUri(7), "f/4"));
    }

    function test_add_accessControl(address user) public {
        vm.assume(user != address(this) && user != ADMIN && user != MINTER);
        vm.startPrank(user);
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addTokenUris(_ids(1), "f");
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addTokenUrisToRange(1, 1, "f");
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addUriToRange(1, 1, "u");
        vm.stopPrank();

        vm.prank(ADMIN);
        c.addTokenUris(_ids(1), "a");
        vm.startPrank(MINTER);
        c.addTokenUrisToRange(1, 1, "b");
        c.addUriToRange(1, 1, "m");
        vm.stopPrank();
        _assertUris(1, _list("mint1", "a/0", "b/0", "m"));
    }

    /// @dev refs and ranges merge in the order they were added
    function test_order_interleaved() public {
        c.addTokenUris(_ids(3), "a");
        c.addTokenUrisToRange(3, 7, "b");
        c.addTokenUris(_ids(9, 3), "c");
        c.addUriToRange(1, 6, "d");
        string[] memory expected = new string[](5);
        expected[0] = _mintUri(3);
        expected[1] = "a/0";
        expected[2] = "b/0";
        expected[3] = "c/1";
        expected[4] = "d";
        _assertUris(3, expected);
        _assertUris(4, _list(_mintUri(4), "b/1", "d"));
        _assertUris(7, _list(_mintUri(7), "b/4"));
        _assertUris(9, _list(_mintUri(9), "c/0"));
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

    /// @dev every kind of uri, used as-is, and other tokens don't change
    function test_updateTokenUri_onlyThatToken() public {
        c.addTokenUris(_run(3, 5), "ids");
        c.addTokenUrisToRange(3, 7, "folder");
        c.addUriToRange(3, 7, "same");
        _updateOne(4, 0, "new0");
        _updateOne(4, 1, "new1");
        _updateOne(4, 2, "new2");
        _updateOne(4, 3, "new3");
        _assertUris(3, _list(_mintUri(3), "ids/0", "folder/0", "same"));
        _assertUris(4, _list("new0", "new1", "new2", "new3"));
        _assertUris(5, _list(_mintUri(5), "ids/2", "folder/2", "same"));
        // can be updated again
        _updateOne(4, 0, "again0");
        _updateOne(4, 1, "again1");
        _updateOne(4, 2, "again2");
        _updateOne(4, 3, "again3");
        _assertUris(4, _list("again0", "again1", "again2", "again3"));
    }

    function test_updateTokenUri_repeatedId_onlyThatEntry() public {
        c.addTokenUris(_ids(2, 2, 2), "f");
        _updateOne(2, 2, "fixed");
        _assertUris(2, _list("mint2", "f/0", "fixed", "f/2"));
    }

    /// @dev range id 1 and ref index 1 on the same token must not share an updated uri
    function test_updateTokenUri_refAndRangeDontCollide() public {
        c.addUriToRange(10, 14, "other"); // range 0
        c.addTokenUris(_ids(3), "ref"); // token 3, ref 1
        c.addTokenUrisToRange(3, 7, "range"); // range 1
        _updateOne(3, 1, "newRef");
        _assertUris(3, _list(_mintUri(3), "newRef", "range/0"));
        _updateOne(3, 2, "newRange");
        _assertUris(3, _list(_mintUri(3), "newRef", "newRange"));
        _assertUris(4, _list(_mintUri(4), "range/1"));
    }

    function test_updateTokenUri_pinAndFloatSeeIt() public {
        c.addUriToRange(3, 7, "same");
        vm.prank(COLLECTOR);
        c.pinTokenURI(3, 1);
        c.setUnpinnedFloatState(true);
        c.updateTokenUri(3, 1, "fixed3");
        c.updateTokenUri(4, 1, "fixed4");
        assertEq(c.tokenURI(3), "fixed3"); // pinned
        assertEq(c.tokenURI(4), "fixed4"); // floating
    }

    /////////////////////////////////////////////////////////////////////
    // updateSharedUri: every token of an add call
    /////////////////////////////////////////////////////////////////////

    /// @dev shared update through `tokenId` at `index`, checking for exactly one BatchMetadataUpdate event
    function _updateAll(uint256 tokenId, uint256 index, string memory uri, uint256 from, uint256 to) internal {
        vm.expectEmit(true, true, true, true, address(c));
        emit BatchMetadataUpdate(from, to);
        vm.recordLogs();
        c.updateSharedUri(tokenId, index, uri);
        assertEq(vm.getRecordedLogs().length, 1);
    }

    /// @dev every kind of added uri; folders keep each token's position
    function test_updateSharedUri_everyToken() public {
        c.addTokenUris(_ids(7, 3, 5), "ids");
        c.addTokenUrisToRange(3, 7, "folder");
        c.addUriToRange(3, 7, "same");
        _updateAll(3, 1, "ids2", 1, 24); // the ids can be anywhere, so the whole collection refreshes
        _updateAll(5, 2, "folder2", 3, 7);
        _updateAll(7, 3, "same2", 3, 7);
        _assertUris(7, _list(_mintUri(7), "ids2/0", "folder2/4", "same2"));
        _assertUris(3, _list(_mintUri(3), "ids2/1", "folder2/0", "same2"));
        _assertUris(5, _list(_mintUri(5), "ids2/2", "folder2/2", "same2"));
        _assertUris(4, _list(_mintUri(4), "folder2/1", "same2"));
    }

    /// @dev a token with its own version keeps it, and other tokens can still be changed through it
    function test_updateSharedUri_keepsTokenVersions() public {
        c.addUriToRange(3, 7, "u");
        c.updateTokenUri(4, 1, "own");
        c.updateSharedUri(4, 1, "v");
        _assertUris(3, _list(_mintUri(3), "v"));
        _assertUris(4, _list(_mintUri(4), "own"));
    }

    function test_updateSharedUri_onlyTheChosenCall() public {
        c.addUriToRange(3, 7, "first");
        c.addUriToRange(3, 7, "second");
        c.updateSharedUri(3, 2, "changed");
        _assertUris(3, _list(_mintUri(3), "first", "changed"));
        _assertUris(4, _list(_mintUri(4), "first", "changed"));
    }

    function test_update_errors(address user) public {
        vm.assume(user != address(this) && user != ADMIN);
        c.addUriToRange(3, 3, "u");
        bytes memory notAllowed =
            abi.encodeWithSelector(OwnableAccessControlUpgradeable.NotRoleOrOwner.selector, c.ADMIN_ROLE());

        // approved mint contracts can add, but not update
        address[2] memory callers = [user, MINTER];
        for (uint256 i = 0; i < callers.length; i++) {
            vm.startPrank(callers[i]);
            vm.expectRevert(notAllowed);
            c.updateTokenUri(3, 1, "x");
            vm.expectRevert(notAllowed);
            c.updateSharedUri(3, 1, "x");
            vm.stopPrank();
        }

        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateTokenUri(3, 1, "");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateSharedUri(3, 1, "");
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.updateTokenUri(3, 2, "x");
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.updateSharedUri(3, 2, "x");
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.updateSharedUri(3, 0, "x"); // mint uris aren't shared
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.updateTokenUri(25, 0, "x");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.updateSharedUri(25, 1, "x");

        vm.startPrank(ADMIN);
        c.updateSharedUri(3, 1, "admin");
        _assertUris(3, _list(_mintUri(3), "admin"));
        c.updateTokenUri(3, 1, "admin2");
        _assertUris(3, _list(_mintUri(3), "admin2"));
        vm.stopPrank();
    }

    /////////////////////////////////////////////////////////////////////
    // identifying shared uris
    /////////////////////////////////////////////////////////////////////

    function _assertInfo(
        uint256 tokenId,
        uint256 index,
        IERC7160TL.UriSource source,
        uint256 sourceId,
        uint256 from,
        uint256 to,
        bool isUpdated
    ) internal view {
        IERC7160TL.TokenUriInfo memory info = c.getTokenUriInfo(tokenId, index);
        assertEq(uint256(info.source), uint256(source), "source");
        assertEq(info.sourceId, sourceId, "sourceId");
        assertEq(info.fromTokenId, from, "from");
        assertEq(info.toTokenId, to, "to");
        assertEq(info.isUpdated, isUpdated, "isUpdated");
    }

    function test_getTokenUriInfo() public {
        c.addTokenUris(_ids(20), "first"); // addTokenUris call 0
        c.addTokenUris(_ids(7, 3), "ids"); // addTokenUris call 1
        c.addTokenUrisToRange(3, 7, "folder"); // range 0
        c.addUriToRange(1, 24, "same"); // range 1

        _assertInfo(3, 0, IERC7160TL.UriSource.Mint, 0, 0, 0, false);
        _assertInfo(3, 1, IERC7160TL.UriSource.TokenIds, 1, 0, 0, false);
        _assertInfo(7, 1, IERC7160TL.UriSource.TokenIds, 1, 0, 0, false); // same call, same id
        _assertInfo(3, 2, IERC7160TL.UriSource.FolderRange, 0, 3, 7, false);
        _assertInfo(3, 3, IERC7160TL.UriSource.SharedRange, 1, 1, 24, false);
        _assertInfo(12, 1, IERC7160TL.UriSource.SharedRange, 1, 1, 24, false); // different index, same range

        // a token's own version is flagged for that token and that uri only
        c.updateTokenUri(3, 3, "own");
        _assertInfo(3, 3, IERC7160TL.UriSource.SharedRange, 1, 1, 24, true);
        _assertInfo(3, 2, IERC7160TL.UriSource.FolderRange, 0, 3, 7, false);
        _assertInfo(12, 1, IERC7160TL.UriSource.SharedRange, 1, 1, 24, false);
        // a shared update isn't a token's own version
        c.updateSharedUri(12, 1, "same2");
        _assertInfo(12, 1, IERC7160TL.UriSource.SharedRange, 1, 1, 24, false);

        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.getTokenUriInfo(3, 4);
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.getTokenUriInfo(25, 0);
    }

    function test_getUriRanges() public {
        assertEq(c.getUriRanges().length, 0);
        c.addTokenUris(_ids(3, 5), "ids"); // not a range
        c.addTokenUrisToRange(3, 7, "folder");
        c.addUriToRange(1, 24, "same");
        c.updateSharedUri(12, 1, "same2");
        IERC7160TL.UriRange[] memory ranges = c.getUriRanges();
        assertEq(ranges.length, 2);
        assertEq(ranges[0].fromTokenId, 3);
        assertEq(ranges[0].toTokenId, 7);
        assertTrue(ranges[0].isFolder);
        assertEq(ranges[0].uri, "folder");
        assertEq(ranges[1].fromTokenId, 1);
        assertEq(ranges[1].toTokenId, 24);
        assertFalse(ranges[1].isFolder);
        assertEq(ranges[1].uri, "same2");
    }

    /////////////////////////////////////////////////////////////////////
    // pins and float
    /////////////////////////////////////////////////////////////////////

    function test_pin_staysOnEntry_asMoreAreAdded() public {
        c.addUriToRange(3, 7, "range");
        c.addTokenUris(_ids(3), "ref");

        vm.prank(COLLECTOR);
        vm.expectEmit(true, true, true, true, address(c));
        emit TokenUriPinned(3, 1);
        c.pinTokenURI(3, 1);
        assertEq(c.tokenURI(3), "range");

        c.addTokenUrisToRange(3, 7, "later");
        c.addTokenUris(_ids(4, 3), "later2");
        (uint256 index, string[] memory uris, bool pinned) = c.tokenURIs(3);
        assertTrue(pinned);
        assertEq(index, 1);
        assertEq(uris[index], "range");
        assertEq(c.tokenURI(3), "range");

        vm.prank(COLLECTOR);
        c.pinTokenURI(3, 2);
        assertEq(c.tokenURI(3), "ref/0");
        vm.prank(COLLECTOR);
        c.pinTokenURI(3, 0);
        assertEq(c.tokenURI(3), _mintUri(3));
    }

    function test_pin_seesSharedUpdate() public {
        c.addUriToRange(3, 7, "range");
        vm.prank(COLLECTOR);
        c.pinTokenURI(3, 1);
        c.updateSharedUri(4, 1, "fixed");
        assertEq(c.tokenURI(3), "fixed");
    }

    function test_pin_invalidIndex() public {
        c.addUriToRange(3, 7, "range");
        c.addUriToRange(5, 9, "other"); // doesn't cover 3
        vm.prank(COLLECTOR);
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.pinTokenURI(3, 2);
    }

    function test_float_picksLatestOfRefsAndRanges() public {
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(3), _mintUri(3)); // nothing added

        c.addTokenUris(_ids(3), "ref1");
        assertEq(c.tokenURI(3), "ref1/0");
        c.addTokenUrisToRange(3, 7, "r");
        assertEq(c.tokenURI(3), "r/0");
        assertEq(c.tokenURI(4), "r/1");
        c.addUriToRange(5, 9, "miss"); // range not covering 3
        assertEq(c.tokenURI(3), "r/0");
        c.addTokenUris(_ids(4, 3), "ref2");
        assertEq(c.tokenURI(3), "ref2/1");

        c.setUnpinnedFloatState(false);
        assertEq(c.tokenURI(3), _mintUri(3));
    }

    /////////////////////////////////////////////////////////////////////
    // model check: random adds and updates against a reference model
    /////////////////////////////////////////////////////////////////////

    uint256 constant N = 24; // tokens 1..24 from setUp

    // model: each add call stores one base; each token holds its entries in order
    struct Entry {
        uint256 callId;
        uint256 suffix; // folder position + 1, or 0
        string own; // set by updateTokenUri
        IERC7160TL.UriSource source;
    }

    string[] internal _bases;
    mapping(uint256 => Entry[]) internal _entries;
    mapping(uint256 => mapping(uint256 => bool)) internal _refreshed; // op => token => in a refresh event
    uint256 internal _op;

    function _modelUris(uint256 tokenId) internal view returns (string[] memory out) {
        uint256 n = _entries[tokenId].length;
        out = new string[](n + 1);
        out[0] = _mintUri(tokenId);
        for (uint256 i = 0; i < n; i++) {
            Entry storage e = _entries[tokenId][i];
            string memory base = _bases[e.callId];
            out[i + 1] = bytes(e.own).length != 0 ? e.own : e.suffix == 0 ? base : _f(base, e.suffix - 1);
        }
    }

    function _readRefreshEvents() internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == MetadataUpdate.selector) {
                _refreshed[_op][abi.decode(logs[i].data, (uint256))] = true;
            } else if (logs[i].topics[0] == BatchMetadataUpdate.selector) {
                (uint256 from, uint256 to) = abi.decode(logs[i].data, (uint256, uint256));
                assertLe(to, N);
                for (uint256 id = from; id <= to; id++) {
                    _refreshed[_op][id] = true;
                }
            }
        }
    }

    function _record(uint256 tokenId, uint256 suffix, IERC7160TL.UriSource source) internal {
        _entries[tokenId].push(Entry(_bases.length, suffix, "", source));
        assertTrue(_refreshed[_op][tokenId]);
    }

    function _randomAdd(uint256 r, string memory uri) internal {
        uint256 from = 1 + ((r >> 8) % N);
        uint256 to = from + ((r >> 16) % (N - from + 1));
        uint256 kind = (r >> 40) % 3;
        vm.recordLogs();
        if (kind == 0) {
            // any ids, repeats allowed
            uint256[] memory ids = new uint256[](1 + ((r >> 8) % 8));
            for (uint256 i = 0; i < ids.length; i++) {
                ids[i] = 1 + (uint256(keccak256(abi.encode(r, i))) % N);
            }
            c.addTokenUris(ids, uri);
            _readRefreshEvents();
            for (uint256 i = 0; i < ids.length; i++) {
                _record(ids[i], i + 1, IERC7160TL.UriSource.TokenIds);
            }
        } else {
            if (kind == 1) c.addTokenUrisToRange(from, to, uri);
            else c.addUriToRange(from, to, uri);
            _readRefreshEvents();
            for (uint256 id = from; id <= to; id++) {
                if (kind == 1) _record(id, id - from + 1, IERC7160TL.UriSource.FolderRange);
                else _record(id, 0, IERC7160TL.UriSource.SharedRange);
            }
        }
        _bases.push(uri);
    }

    function _randomUpdate(uint256 r, string memory uri) internal {
        uint256 tokenId = 1 + ((r >> 8) % N);
        uint256 n = _entries[tokenId].length;
        if (n == 0) return;
        uint256 i = (r >> 16) % n;
        vm.recordLogs();
        if (r % 2 == 0) {
            c.updateTokenUri(tokenId, i + 1, uri);
            _entries[tokenId][i].own = uri;
            _readRefreshEvents();
            assertTrue(_refreshed[_op][tokenId]);
            return;
        }
        uint256 callId = _entries[tokenId][i].callId;
        c.updateSharedUri(tokenId, i + 1, uri);
        _bases[callId] = uri;
        _readRefreshEvents();
        for (uint256 id = 1; id <= N; id++) {
            for (uint256 k = 0; k < _entries[id].length; k++) {
                if (_entries[id][k].callId == callId) assertTrue(_refreshed[_op][id]);
            }
        }
    }

    /// @dev getTokenUriInfo agrees with the model, and with what is stored in the range it points to
    function _checkInfo(uint256 tokenId, uint256 index) internal view {
        Entry storage e = _entries[tokenId][index - 1];
        IERC7160TL.TokenUriInfo memory info = c.getTokenUriInfo(tokenId, index);
        assertEq(uint256(info.source), uint256(e.source));
        assertEq(info.isUpdated, bytes(e.own).length != 0);
        if (e.source == IERC7160TL.UriSource.TokenIds) return;
        IERC7160TL.UriRange memory range = c.getUriRanges()[info.sourceId];
        assertEq(range.uri, _bases[e.callId]);
        assertEq(range.fromTokenId, info.fromTokenId);
        assertEq(range.toTokenId, info.toTokenId);
        assertTrue(tokenId >= info.fromTokenId && tokenId <= info.toTokenId);
    }

    function testFuzz_model(uint256 seed) public {
        for (_op = 0; _op < 14; _op++) {
            uint256 r = uint256(keccak256(abi.encode(seed, _op)));
            string memory uri = string(abi.encodePacked("u", _op.toString()));
            if ((r >> 32) % 3 == 0) {
                _randomUpdate(r, uri);
                continue;
            }
            _randomAdd(r, uri);
        }

        c.setUnpinnedFloatState(true);
        for (uint256 tokenId = 1; tokenId <= N; tokenId++) {
            string[] memory expected = _modelUris(tokenId);
            _assertUris(tokenId, expected);
            // float shows the last added uri
            assertEq(c.tokenURI(tokenId), expected[expected.length - 1]);
            // every index pins to the same uri tokenURIs shows, and nothing past the end can be pinned
            for (uint256 i = 0; i < expected.length; i++) {
                vm.prank(COLLECTOR);
                c.pinTokenURI(tokenId, i);
                assertEq(c.tokenURI(tokenId), expected[i]);
                (uint256 index,,) = c.tokenURIs(tokenId);
                assertEq(index, i);
                if (i > 0) _checkInfo(tokenId, i);
            }
            vm.prank(COLLECTOR);
            vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
            c.pinTokenURI(tokenId, expected.length);
        }
    }
}
