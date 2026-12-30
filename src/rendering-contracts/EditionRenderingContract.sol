// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin-contracts-upgradeable-5.6.1/proxy/utils/Initializable.sol";
import {IERC165} from "@openzeppelin-contracts-5.6.1/utils/introspection/IERC165.sol";
import {IRenderingContract} from "../interfaces/IRenderingContract.sol";

/// @title Edition Rendering Contract Base
/// @notice A rendering contract that returns a single uri for ERC-721 editions
/// @dev Inherit EditionRenderingContractBase and call __EditionRenderingContract_init from your own initializer.
///      The base has no public initializer. Override _tokenURI to customize rendering after the NFT caller check.
/// @author mpeyfuss
/// @custom:version 4.2.0
abstract contract EditionRenderingContractBase is Initializable, IRenderingContract {
    /////////////////////////////////////////////////////////////////////
    // STORAGE
    /////////////////////////////////////////////////////////////////////

    /// @custom:storage-location erc7201:transientlabs.storage.EditionRenderingContract
    struct EditionRenderingContractStorage {
        address nftContract;
        string uri;
    }

    // keccak256(abi.encode(uint256(keccak256("transientlabs.storage.EditionRenderingContract")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant EditionRenderingContractStorageLocation =
        0x53247f728159e58ce1d95310c412ca8183fd2b97ab46990979fc19598f15cf00;

    /// @dev Access the renderer's ERC-7201 namespace independently of child storage.
    function _getEditionRenderingContractStorage() internal pure returns (EditionRenderingContractStorage storage $) {
        assembly ("memory-safe") {
            $.slot := EditionRenderingContractStorageLocation
        }
    }

    /////////////////////////////////////////////////////////////////////
    // EVENTS
    /////////////////////////////////////////////////////////////////////

    event UriSet(string uri);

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

    /// @notice Initialization logic for EditionRenderingContract
    /// @dev Call this from a child's initializer (the child initializer must be guarded by `initializer`)
    /// @param initNftContract The nft contract this renderer serves
    /// @param initUri The single uri returned for every token
    function __EditionRenderingContract_init(address initNftContract, string memory initUri)
        internal
        virtual
        onlyInitializing
    {
        if (initNftContract == address(0) || initNftContract.code.length == 0) revert InvalidAddress();
        _getEditionRenderingContractStorage().nftContract = initNftContract;
        _setUri(initUri);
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
        return _getEditionRenderingContractStorage().nftContract;
    }

    /// @notice Function to get the single uri returned for every token
    function getUri() public view virtual returns (string memory) {
        return _getEditionRenderingContractStorage().uri;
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
    function _tokenURI(
        uint256 /* tokenId */
    )
        internal
        view
        virtual
        returns (string memory)
    {
        return _getEditionRenderingContractStorage().uri;
    }

    /// @notice Sets the single uri and emits UriSet
    function _setUri(string memory uri) internal virtual {
        _getEditionRenderingContractStorage().uri = uri;
        emit UriSet(uri);
    }
}

/// @title Edition Rendering Contract
/// @notice Deploy directly or as an ERC-1167 clone. For a custom initializer, inherit EditionRenderingContractBase.
/// @custom:version 4.2.0
contract EditionRenderingContract is EditionRenderingContractBase {
    /// @param disable Disable initialization on the implementation when deploying for clones.
    constructor(bool disable) EditionRenderingContractBase(disable) {}

    /// @notice Initialize the renderer for one NFT contract.
    /// @param initNftContract The nft contract this renderer serves
    /// @param initUri The single uri returned for every token
    function initialize(address initNftContract, string memory initUri) external initializer {
        __EditionRenderingContract_init(initNftContract, initUri);
    }
}
