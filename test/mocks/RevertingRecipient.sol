// SPDX-License-Identifier: MIT

pragma solidity 0.8.34;

/**
 * @title RevertingRecipient
 * @dev Rejects ETH with a custom error, to test revert reason bubbling
 */
contract RevertingRecipient {
    error Rejected();

    receive() external payable {
        revert Rejected();
    }
}
