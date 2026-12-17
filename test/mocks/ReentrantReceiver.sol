// SPDX-License-Identifier: MIT

pragma solidity 0.8.34;

import {DAO} from "../../src/DAO.sol";

/**
 * @title ReentrantReceiver
 * @dev Re-enters dao.execute(targetId) when it receives ETH, to test the reentrancy guard
 */
contract ReentrantReceiver {
    DAO public immutable dao;
    uint256 public targetId;

    constructor(DAO dao_) {
        dao = dao_;
    }

    function setTargetId(uint256 id) external {
        targetId = id;
    }

    /**
     * @dev Bubbles up the DAO revert, so the outer execute reverts too
     */
    receive() external payable {
        dao.execute(targetId);
    }
}
