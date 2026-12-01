// SPDX-License-Identifier: MIT

pragma solidity 0.8.34;

import {Test} from "forge-std/Test.sol";
import {GovernanceToken} from "../src/GovernanceToken.sol";
import {IVotes} from "@openzeppelin/contracts/governance/utils/IVotes.sol";
import {Votes} from "@openzeppelin/contracts/governance/utils/Votes.sol";

contract GovernanceTokenTest is Test {
    GovernanceToken governanceToken;
    address owner;
    address user;
    address user2;

    uint256 public constant INITIAL_SUPPLY = 1_000e18;

    function setUp() public {
        owner = makeAddr("owner");
        user = makeAddr("user");
        user2 = makeAddr("user2");
        vm.prank(owner);
        governanceToken = new GovernanceToken("Gov Token", "GTK", INITIAL_SUPPLY);
    }

    function test_Constructor_MintsFixedSupplyToDeployer() public view {
        assertEq(governanceToken.totalSupply(), INITIAL_SUPPLY);
        assertEq(governanceToken.balanceOf(owner), INITIAL_SUPPLY);
        assertEq(governanceToken.getVotes(owner), 0);
    }

    function test_Delegate_TokensStayWithDelegator() public {
        uint256 amount = 100e18;
        _fundAndSelfDelegate(user, amount);

        uint256 userBalanceBefore = governanceToken.balanceOf(user);
        vm.prank(user);
        governanceToken.delegate(user2);
        uint256 userBalanceAfter = governanceToken.balanceOf(user);
        uint256 user2Balance = governanceToken.balanceOf(user2);

        assertEq(userBalanceBefore, userBalanceAfter);
        assertEq(user2Balance, 0);
        assertEq(governanceToken.getVotes(user2), amount);
        assertEq(governanceToken.delegates(user), user2);
    }

    function test_Delegate_RedelegateMovesVotes() public {
        address user3 = makeAddr("user3");
        uint256 amount = 100e18;
        _fundAndSelfDelegate(user, amount);

        vm.startPrank(user);
        governanceToken.delegate(user2);

        uint256 userBalanceBefore = governanceToken.balanceOf(user);
        governanceToken.delegate(user3);
        uint256 userBalanceAfter = governanceToken.balanceOf(user);
        vm.stopPrank();

        assertEq(governanceToken.getVotes(user2), 0);
        assertEq(governanceToken.getVotes(user3), amount);
        assertEq(governanceToken.delegates(user), user3);
        assertEq(userBalanceBefore, userBalanceAfter);
    }

    function test_Delegate_EmitsDelegateChanged() public {
        uint256 amount = 100e18;
        _fundAndSelfDelegate(user, amount);

        vm.expectEmit(true, true, true, true, address(governanceToken));
        emit IVotes.DelegateChanged(user, user, user2);
        vm.prank(user);
        governanceToken.delegate(user2);
    }

    function test_GetVotes_ReturnsZeroWhenNotDelegated() public {
        uint256 amount = 100e18;
        vm.prank(owner);
        governanceToken.transfer(user, amount);

        assertEq(governanceToken.balanceOf(user), amount);
        assertEq(governanceToken.getVotes(user), 0);
        assertEq(governanceToken.delegates(user), address(0));
    }

    function test_GetPastVotes_ReturnsCheckpointedValue() public {
        uint256 amount = 100e18;
        _fundAndSelfDelegate(user, amount);
        uint256 time0 = governanceToken.clock();
        skip(1);

        uint256 extra = 50e18;
        vm.prank(owner);
        governanceToken.transfer(user, extra);
        uint256 time1 = governanceToken.clock();
        skip(1);

        assertEq(governanceToken.getPastVotes(user, time0), amount);
        assertEq(governanceToken.getPastVotes(user, time1), amount + extra);
        assertEq(governanceToken.getVotes(user), amount + extra);
    }

    function test_GetPastVotes_RevertWhen_TimepointNotInPast() public {
        uint256 amount = 100e18;
        _fundAndSelfDelegate(user, amount);
        uint256 now_ = governanceToken.clock();

        vm.expectRevert(abi.encodeWithSelector(Votes.ERC5805FutureLookup.selector, now_, now_));
        governanceToken.getPastVotes(user, now_);
    }

    function test_Clock_ReturnsBlockTimestamp() public {
        uint256 before = governanceToken.clock();
        skip(1 days);

        assertEq(uint256(governanceToken.clock()), block.timestamp);
        assertEq(governanceToken.clock(), before + 1 days);
    }

    function test_ClockMode_ReturnsTimestampMode() public view {
        assertEq(governanceToken.CLOCK_MODE(), "mode=timestamp");
    }

    function test_Transfer_MovesVotesBetweenDelegates() public {
        uint256 amount = 100e18;
        _fundAndSelfDelegate(user, amount);
        _fundAndSelfDelegate(user2, amount);

        uint256 sent = 30e18;
        vm.prank(user);
        governanceToken.transfer(user2, sent);

        assertEq(governanceToken.getVotes(user), amount - sent);
        assertEq(governanceToken.getVotes(user2), amount + sent);
        assertEq(governanceToken.totalSupply(), INITIAL_SUPPLY);
    }

    function _fundAndSelfDelegate(address user_, uint256 amount) internal {
        vm.prank(owner);
        governanceToken.transfer(user_, amount);
        vm.prank(user_);
        governanceToken.delegate(user_);
    }
}
