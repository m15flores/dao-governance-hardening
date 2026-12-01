// SPDX-License-Identifier: MIT

pragma solidity 0.8.34;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {ERC20Votes} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Votes.sol";
import {Nonces} from "@openzeppelin/contracts/utils/Nonces.sol";
import {ERC6372Utils} from "@openzeppelin/contracts/utils/ERC6372Utils.sol";
import {Time} from "@openzeppelin/contracts/utils/types/Time.sol";

/**
 * @title GovernanceToken
 * @dev Fixed-supply ERC20 used for voting power by the DAO
 */
contract GovernanceToken is ERC20, ERC20Permit, ERC20Votes {
    /**
     * @dev Deploys the token and mints the whole fixed supply to the deployer
     * @param name Token name, also used as the EIP-712 domain name
     * @param symbol Token symbol
     * @param initialSupply Total fixed supply
     */
    constructor(string memory name, string memory symbol, uint256 initialSupply) ERC20(name, symbol) ERC20Permit(name) {
        _mint(msg.sender, initialSupply);
    }

    /**
     * @dev Returns the current nonce of an account for signed operations
     *      Required override because ERC20Permit and Votes define nonces()
     * @param owner Address of the owner
     * @return The next nonce to be used by owner
     */
    function nonces(address owner) public view override(ERC20Permit, Nonces) returns (uint256) {
        return super.nonces(owner);
    }

    /**
     * @dev Returns the current timepoint used for vote checkpoints
     * @return The current block timestamp as uint48
     */
    function clock() public view override returns (uint48) {
        return Time.timestamp();
    }

    /**
     * @dev Returns the clock mode used by this token
     * @return The string mode
     */
    function CLOCK_MODE() public view override returns (string memory) {
        return ERC6372Utils.timestampClockMode(clock);
    }

    /**
     * @dev Require override because ERC20 and ERC20Votes define _update
     * @param from Sender address
     * @param to Receiver address
     * @param value Amount of tokens
     */
    function _update(address from, address to, uint256 value) internal override(ERC20, ERC20Votes) {
        super._update(from, to, value);
    }
}
