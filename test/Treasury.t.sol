// SPDX-License-Identifier: MIT

pragma solidity 0.8.34;

import {Test} from "forge-std/Test.sol";
import {Treasury} from "../src/Treasury.sol";
import {RevertingRecipient} from "./mocks/RevertingRecipient.sol";
import {RejectingRecipient} from "./mocks/RejectingRecipient.sol";
import {FeeOnTransferMockERC20} from "./mocks/FeeOnTransferMockERC20.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import {Errors} from "@openzeppelin/contracts/utils/Errors.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

contract TreasuryTest is Test {
    address public dao;
    address public user;
    Treasury public treasury;
    ERC20Mock public mockToken;

    uint256 public constant INITIAL_SUPPLY_TOKEN = 1_000e18;
    uint256 public constant INITIAL_SUPPLY_ETH = 1_000 ether;

    function setUp() public {
        user = makeAddr("user");
        dao = makeAddr("dao");

        vm.prank(dao);
        treasury = new Treasury();

        mockToken = new ERC20Mock();
        mockToken.mint(address(treasury), INITIAL_SUPPLY_TOKEN);
        mockToken.mint(user, INITIAL_SUPPLY_TOKEN);

        vm.deal(address(treasury), INITIAL_SUPPLY_ETH);
        vm.deal(user, INITIAL_SUPPLY_ETH);
    }

    function test_Constructor_SetsDeployerAsDAO() public view {
        assertEq(treasury.dao(), dao);
    }

    function test_Spend_SendsETH() public {
        uint256 amount = 1 ether;
        address ethAddr = treasury.ETH();

        uint256 recipientBalanceBefore = user.balance;
        uint256 treasuryBalanceBefore = address(treasury).balance;
        vm.prank(dao);
        treasury.spend(ethAddr, user, amount);

        uint256 recipientBalanceAfter = user.balance;
        uint256 treasuryBalanceAfter = address(treasury).balance;

        assertEq(recipientBalanceAfter - recipientBalanceBefore, amount);
        assertEq(treasuryBalanceBefore - treasuryBalanceAfter, amount);
    }

    function test_Spend_EmitsTreasurySpentOnETH() public {
        uint256 amount = 1 ether;
        address ethAddr = treasury.ETH();

        vm.expectEmit(true, true, false, true, address(treasury));
        emit Treasury.TreasurySpent(ethAddr, user, amount);
        vm.prank(dao);
        treasury.spend(ethAddr, user, amount);
    }

    function test_Spend_SendsERC20() public {
        uint256 amount = 100e18;

        uint256 recipientBalanceBefore = mockToken.balanceOf(user);
        uint256 treasuryBalanceBefore = mockToken.balanceOf(address(treasury));
        vm.prank(dao);
        treasury.spend(address(mockToken), user, amount);

        uint256 recipientBalanceAfter = mockToken.balanceOf(user);
        uint256 treasuryBalanceAfter = mockToken.balanceOf(address(treasury));

        assertEq(recipientBalanceAfter - recipientBalanceBefore, amount);
        assertEq(treasuryBalanceBefore - treasuryBalanceAfter, amount);
    }

    function test_Spend_EmitsTreasurySpentOnERC20() public {
        uint256 amount = 100e18;

        vm.expectEmit(true, true, false, true, address(treasury));
        emit Treasury.TreasurySpent(address(mockToken), user, amount);
        vm.prank(dao);
        treasury.spend(address(mockToken), user, amount);
    }

    function testFuzz_Spend_ERC20(uint256 amount) public {
        amount = bound(amount, 1, INITIAL_SUPPLY_TOKEN);

        uint256 recipientBalanceBefore = mockToken.balanceOf(user);
        uint256 treasuryBalanceBefore = mockToken.balanceOf(address(treasury));
        vm.prank(dao);
        treasury.spend(address(mockToken), user, amount);

        uint256 recipientBalanceAfter = mockToken.balanceOf(user);
        uint256 treasuryBalanceAfter = mockToken.balanceOf(address(treasury));

        assertEq(recipientBalanceAfter - recipientBalanceBefore, amount);
        assertEq(treasuryBalanceBefore - treasuryBalanceAfter, amount);
    }

    function testFuzz_Spend_RevertWhen_CallerIsNotDAO(address caller) public {
        uint256 amount = 1 ether;
        address ethAddr = treasury.ETH();

        vm.assume(caller != dao);

        vm.expectRevert(Treasury.NotDAO.selector);
        vm.prank(caller);
        treasury.spend(ethAddr, user, amount);
    }

    function test_Spend_RevertWhen_InsufficientETHBalance() public {
        uint256 amount = INITIAL_SUPPLY_ETH + 1;
        uint256 balance = address(treasury).balance;
        address ethAddr = treasury.ETH();

        vm.expectRevert(abi.encodeWithSelector(Errors.InsufficientBalance.selector, balance, amount));
        vm.prank(dao);
        treasury.spend(ethAddr, user, amount);
    }

    function test_Spend_RevertWhen_InsufficientTokenBalance() public {
        uint256 amount = mockToken.balanceOf(address(treasury)) + 1;

        vm.expectRevert(Treasury.InsufficientTokenBalance.selector);
        vm.prank(dao);
        treasury.spend(address(mockToken), user, amount);
    }

    function test_Spend_RevertWhen_RecipientRejectsETH() public {
        uint256 amount = 1 ether;
        address ethAddr = treasury.ETH();
        RejectingRecipient rejectingRecipient = new RejectingRecipient();

        vm.expectRevert(Errors.FailedCall.selector);
        vm.prank(dao);
        treasury.spend(ethAddr, address(rejectingRecipient), amount);
    }

    function test_Spend_RevertWhen_RecipientReverts() public {
        uint256 amount = 1 ether;
        address ethAddr = treasury.ETH();
        RevertingRecipient revertingRecipient = new RevertingRecipient();

        vm.expectRevert(RevertingRecipient.Rejected.selector);
        vm.prank(dao);
        treasury.spend(ethAddr, address(revertingRecipient), amount);
    }

    function test_Spend_RevertWhen_CallerIsNotDAO() public {
        uint256 amount = INITIAL_SUPPLY_TOKEN / 2;
        address randomUser = makeAddr("randomUser");

        vm.expectRevert(Treasury.NotDAO.selector);
        vm.prank(randomUser);
        treasury.spend(address(mockToken), user, amount);
    }

    function test_Spend_RevertWhen_AmountIsZero() public {
        uint256 amount = 0;

        vm.expectRevert(Treasury.ZeroAmount.selector);
        vm.prank(dao);
        treasury.spend(address(mockToken), user, amount);
    }

    function test_Spend_RevertWhen_RecipientIsZeroAddress() public {
        uint256 amount = INITIAL_SUPPLY_TOKEN / 2;

        vm.expectRevert(Treasury.ZeroAddress.selector);
        vm.prank(dao);
        treasury.spend(address(mockToken), address(0), amount);
    }

    function test_Fund_TransfersTokens() public {
        uint256 amount = 100e18;
        uint256 userBalanceBefore = mockToken.balanceOf(user);
        uint256 treasuryBalanceBefore = mockToken.balanceOf(address(treasury));

        vm.startPrank(user);
        mockToken.approve(address(treasury), amount);
        treasury.fund(address(mockToken), amount);
        vm.stopPrank();

        uint256 userBalanceAfter = mockToken.balanceOf(user);
        uint256 treasuryBalanceAfter = mockToken.balanceOf(address(treasury));

        assertEq(userBalanceBefore - userBalanceAfter, amount);
        assertEq(treasuryBalanceAfter - treasuryBalanceBefore, amount);
    }

    function test_Fund_EmitsTreasuryFunded() public {
        uint256 amount = 100e18;

        vm.startPrank(user);
        mockToken.approve(address(treasury), amount);

        vm.expectEmit(true, true, false, true, address(treasury));
        emit Treasury.TreasuryFunded(address(mockToken), user, amount);
        treasury.fund(address(mockToken), amount);
        vm.stopPrank();
    }

    function test_Fund_EmitsReceivedAmountWithFeeOnTransfer() public {
        FeeOnTransferMockERC20 feeToken = new FeeOnTransferMockERC20();
        uint256 amount = 1_000e18;
        feeToken.mint(user, amount);
        vm.prank(user);
        feeToken.approve(address(treasury), amount);

        uint256 expected = amount - (amount * feeToken.FEE_BPS()) / 10_000;
        uint256 treasuryBalanceBefore = feeToken.balanceOf(address(treasury));

        vm.expectEmit(true, true, false, true, address(treasury));
        emit Treasury.TreasuryFunded(address(feeToken), user, expected);
        vm.prank(user);
        treasury.fund(address(feeToken), amount);

        uint256 treasuryBalanceAfter = feeToken.balanceOf(address(treasury));
        assertEq(treasuryBalanceAfter - treasuryBalanceBefore, expected);
    }

    function test_Fund_RevertWhen_AmountIsZero() public {
        uint256 amount = 0;

        vm.expectRevert(Treasury.ZeroAmount.selector);
        vm.prank(user);
        treasury.fund(address(mockToken), amount);
    }

    function test_Fund_RevertWhen_TokenIsZeroAddress() public {
        uint256 amount = 100e18;

        vm.expectRevert(Treasury.ZeroAddress.selector);
        vm.prank(user);
        treasury.fund(address(0), amount);
    }

    function test_Fund_RevertWhen_NotApproved() public {
        uint256 amount = 100e18;

        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(treasury), 0, amount)
        );
        vm.prank(user);
        treasury.fund(address(mockToken), amount);
    }

    function test_Receive_EmitsTreasuryFunded() public {
        uint256 amount = 1 ether;
        address ethAddr = treasury.ETH();
        uint256 treasuryBalanceBefore = address(treasury).balance;

        vm.expectEmit(true, true, false, true, address(treasury));
        emit Treasury.TreasuryFunded(ethAddr, user, amount);
        vm.prank(user);
        (bool success,) = address(treasury).call{value: amount}("");

        uint256 treasuryBalanceAfter = address(treasury).balance;
        assertTrue(success);
        assertEq(treasuryBalanceAfter, treasuryBalanceBefore + amount);
    }

    function testFuzz_Receive_EmitsValue(uint96 amount) public {
        vm.assume(amount > 0);
        vm.deal(user, amount);
        address ethAddr = treasury.ETH();
        uint256 treasuryBalanceBefore = address(treasury).balance;

        vm.expectEmit(true, true, false, true, address(treasury));
        emit Treasury.TreasuryFunded(ethAddr, user, amount);
        vm.prank(user);
        (bool success,) = address(treasury).call{value: amount}("");

        uint256 treasuryBalanceAfter = address(treasury).balance;
        assertTrue(success);
        assertEq(treasuryBalanceAfter, treasuryBalanceBefore + amount);
    }

    function test_Receive_RevertWhen_ValueIsZero() public {
        uint256 amount = 0;

        vm.expectRevert(Treasury.ZeroAmount.selector);
        vm.prank(user);
        (bool success,) = address(treasury).call{value: amount}("");
        success;
    }
}
