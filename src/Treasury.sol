// SPDX-License-Identifier: MIT

pragma solidity 0.8.34;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Address} from "@openzeppelin/contracts/utils/Address.sol";

/**
 * @title Treasury
 * @dev Holds the DAO's ETH and ERC20 funds. Only DAO can spend them.
 *      Deployed by the DAO in its constructor, so 'dao' is set to 'msg.sender' and is immutable
 */
contract Treasury {
    using SafeERC20 for IERC20;

    /// @dev Constant address used to represent ETH
    address public constant ETH = address(0);

    /// @dev The DAO that deployed this treasury
    address public immutable dao;

    /// @dev Thrown when a caller other than the DAO tries to spend
    error NotDAO();

    /// @dev Thrown when an amount of zero is provided
    error ZeroAmount();

    /// @dev Thrown when a zero address is provided where a real address is required
    error ZeroAddress();

    /// @dev Thrown when the treasury holds fewer tokens than required
    error InsufficientTokenBalance();

    /// @dev Emitted when funds enter the treasury through 'fund' or 'receive'
    event TreasuryFunded(address indexed token, address indexed sender, uint256 amount);

    /// @dev Emitted when the DAO spends funds from the treasury
    event TreasurySpent(address indexed token, address indexed to, uint256 amount);

    /// @dev Reverts with 'NotDAO' if the caller is not the DAO
    modifier onlyDAO() {
        if (dao != msg.sender) revert NotDAO();
        _;
    }

    /// @dev Sets the deployer as the DAO
    constructor() {
        dao = msg.sender;
    }

    /**
     * @dev Sends ETH or ERC20 tokens from the treasury to 'to'.
     *      ETH is sent with 'Address.sendValue', which bubbles up the recipient's revert reason
     * @param token token to send, or 'ETH' for ETH
     * @param to Recipient of the funds
     * @param amount Amount to send
     */
    function spend(address token, address to, uint256 amount) external onlyDAO {
        if (amount == 0) revert ZeroAmount();
        if (to == address(0)) revert ZeroAddress();

        emit TreasurySpent(token, to, amount);
        _transferOut(token, to, amount);
    }

    /**
     * @dev Deposits ERC20 tokens into the treasury
     *      Use 'receive' to deposit ETH
     * @param token ERC20 token to deposit
     * @param amount Amount to transfer from the caller
     */
    function fund(address token, uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        if (token == address(0)) revert ZeroAddress();

        IERC20 tokenContract = IERC20(token);
        uint256 balanceBefore = tokenContract.balanceOf(address(this));
        tokenContract.safeTransferFrom(msg.sender, address(this), amount);
        uint256 balanceAfter = tokenContract.balanceOf(address(this));

        emit TreasuryFunded(token, msg.sender, balanceAfter - balanceBefore);
    }

    /**
     * @dev Accepts ETH deposits and emits TreasuryFunded
     *      Reverts with ZeroAmount on zero-value transfers
     */
    receive() external payable {
        if (msg.value == 0) revert ZeroAmount();
        emit TreasuryFunded(ETH, msg.sender, msg.value);
    }

    /**
     * @dev Transfers 'amount' of 'token' (or ETH if token == ETH) to 'to'
     */
    function _transferOut(address token, address to, uint256 amount) private {
        if (token == ETH) {
            // Send ETH
            Address.sendValue(payable(to), amount);
        } else {
            // Send ERC20 token
            IERC20 tokenContract = IERC20(token);
            if (amount > tokenContract.balanceOf(address(this))) revert InsufficientTokenBalance();
            tokenContract.safeTransfer(to, amount);
        }
    }
}
