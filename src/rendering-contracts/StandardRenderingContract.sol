// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin-contracts-upgradeable-5.6.1/proxy/utils/Initializable.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {IERC165} from "@openzeppelin-contracts-5.6.1/utils/introspection/IERC165.sol";
import {IRenderingContract} from "../interfaces/IRenderingContract.sol";

/// @title Standard Rendering Contract Base
/// @notice A rendering contract that maps a base uri to token id
/// @dev Base uri should NOT end in a slash and should point to a folder of files of the format `<tokenId>`
/// @dev Inherit StandardRenderingContractBase and call __StandardRenderingContract_init from your own initializer.
///      The base has no public initializer. Override _tokenURI to customize rendering after the NFT caller check.
/// @author mpeyfuss
/// @custom:version 4.2.0
abstract contract StandardRenderingContractBase is Initializable, IRenderingContract {
    /////////////////////////////////////////////////////////////////////
    // TYPES
    /////////////////////////////////////////////////////////////////////

    using Strings for uint256;

    /////////////////////////////////////////////////////////////////////
    // STORAGE
    /////////////////////////////////////////////////////////////////////

    /// @custom:storage-location erc7201:transientlabs.storage.StandardRenderingContract
    struct StandardRenderingContractStorage {
        address nftContract;
        string baseUri;
    }

    // keccak256(abi.encode(uint256(keccak256("transientlabs.storage.StandardRenderingContract")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant StandardRenderingContractStorageLocation =
        0xc8fa941befe4a109d4be33a30b7769186958de2b4f0cd5c99d316954cb64a300;

    /// @dev Access the renderer's ERC-7201 namespace independently of child storage.
    function _getStandardRenderingContractStorage() internal pure returns (StandardRenderingContractStorage storage $) {
        assembly ("memory-safe") {
            $.slot := StandardRenderingContractStorageLocation
        }
    }

    /////////////////////////////////////////////////////////////////////
    // EVENTS
    /////////////////////////////////////////////////////////////////////

    event BaseUriSet(string baseUri);

    /////////////////////////////////////////////////////////////////////
    // ERRORS
    /////////////////////////////////////////////////////////////////////

    error InvalidAddress();
    error NotNftContract();

    /////////////////////////////////////////////////////////////////////
    // CONSTRUCTOR
    /////////////////////////////////////////////////////////////////////

    /// @param disable Boolean to disable initialization for the implementation contract
    constructor(bool disable) {
        if (disable) _disableInitializers();
    }

    /////////////////////////////////////////////////////////////////////
    // INITIALIZER
    /////////////////////////////////////////////////////////////////////

    /// @notice Initialization logic for StandardRenderingContract
    /// @dev Call this from a child's initializer (the child initializer must be guarded by `initializer`)
    /// @param initNftContract The nft contract this renderer serves
    /// @param initBaseUri The base uri (should NOT end in a slash)
    function __StandardRenderingContract_init(address initNftContract, string memory initBaseUri)
        internal
        virtual
        onlyInitializing
    {
        if (initNftContract == address(0) || initNftContract.code.length == 0) revert InvalidAddress();
        _getStandardRenderingContractStorage().nftContract = initNftContract;
        _setBaseUri(initBaseUri);
    }

    /////////////////////////////////////////////////////////////////////
    // TOKEN URI FUNCTION
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IRenderingContract
    /// @dev Checks the caller with `_checkNftContract`, then returns `_tokenURI(tokenId)`
    function tokenURI(uint256 tokenId) public view returns (string memory) {
        _checkNftContract();
        return _tokenURI(tokenId);
    }

    /////////////////////////////////////////////////////////////////////
    // READ FUNCTIONS
    /////////////////////////////////////////////////////////////////////

    /// @notice The NFT contract served by this renderer.
    function nftContract() public view returns (address) {
        return _getStandardRenderingContractStorage().nftContract;
    }

    /// @notice Function to get the base uri used to build each token pointer (`<baseUri>/<tokenId>`)
    function getBaseUri() public view virtual returns (string memory) {
        return _getStandardRenderingContractStorage().baseUri;
    }

    /////////////////////////////////////////////////////////////////////
    // ERC-165
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view virtual returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(IRenderingContract).interfaceId;
    }

    /////////////////////////////////////////////////////////////////////
    // INTERNAL FUNCTIONS
    /////////////////////////////////////////////////////////////////////

    /// @notice Reverts unless the caller is the nft contract this renderer serves
    /// @dev Not virtual: children can't change who may call `tokenURI`
    function _checkNftContract() internal view {
        if (msg.sender != nftContract()) revert NotNftContract();
    }

    /// @notice Builds the uri for a token, without the caller check
    /// @dev Override to change rendering
    function _tokenURI(uint256 tokenId) internal view virtual returns (string memory) {
        return string(abi.encodePacked(_getStandardRenderingContractStorage().baseUri, "/", tokenId.toString()));
    }

    /// @notice Sets the base uri and emits BaseUriSet
    function _setBaseUri(string memory baseUri) internal virtual {
        _getStandardRenderingContractStorage().baseUri = baseUri;
        emit BaseUriSet(baseUri);
    }
}

/// @title Standard Rendering Contract
/// @notice Deploy directly or as an ERC-1167 clone. For a custom initializer, inherit StandardRenderingContractBase.
/// @custom:version 4.2.0
contract StandardRenderingContract is StandardRenderingContractBase {
    /// @param disable Disable initialization on the implementation when deploying for clones.
    constructor(bool disable) StandardRenderingContractBase(disable) {}

    /// @notice Initialize the renderer for one NFT contract.
    /// @param initNftContract The nft contract this renderer serves
    /// @param initBaseUri The base uri (should NOT end in a slash)
    function initialize(address initNftContract, string memory initBaseUri) external initializer {
        __StandardRenderingContract_init(initNftContract, initBaseUri);
    }
}
