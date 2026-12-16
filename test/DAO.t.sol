// SPDX-License-Identifier: MIT

pragma solidity 0.8.34;

import {Test} from "forge-std/Test.sol";
import {DAO} from "../src/DAO.sol";
import {GovernanceToken} from "../src/GovernanceToken.sol";
import {Treasury} from "../src/Treasury.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";

contract DAOTest is Test {
    address public deployer;
    address public alice;
    address public bob;
    address public carol;
    address public dave;
    address public nonHolder;
    address public recipient;

    GovernanceToken public governanceToken;
    DAO public dao;
    Treasury public treasury;
    ERC20Mock public mockToken;

    uint256 public constant INITIAL_SUPPLY = 1_000_000e18;
    uint256 public constant ALICE_BALANCE = 100_000e18;
    uint256 public constant DAVE_BALANCE = 100_000e18;
    uint256 public constant BOB_BALANCE = 5_000e18;
    uint256 public constant CAROL_BALANCE = 5_000e18;

    uint48 public constant VOTING_DELAY = 1 days;
    uint48 public constant VOTING_PERIOD = 3 days;
    uint48 public constant EXECUTION_DELAY = 2 days;
    uint48 public constant EXECUTION_WINDOW = 7 days;
    uint16 public constant QUORUM_BPS = 400; // 4%
    uint16 public constant PROPOSAL_THRESHOLD_BPS = 100; // 1%, the max allowed

    uint256 public constant TREASURY_ETH = 100 ether;
    uint256 public constant TREASURY_TOKEN = 1_000e18;

    function setUp() public {
        deployer = makeAddr("deployer");
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        carol = makeAddr("carol");
        dave = makeAddr("dave");
        nonHolder = makeAddr("nonHolder");
        recipient = makeAddr("recipient");

        vm.prank(deployer);
        governanceToken = new GovernanceToken("Gov Token", "GTK", INITIAL_SUPPLY);

        _fundAndSelfDelegate(alice, ALICE_BALANCE);
        _fundAndSelfDelegate(bob, BOB_BALANCE);
        _fundAndSelfDelegate(carol, CAROL_BALANCE);
        _fundAndSelfDelegate(dave, DAVE_BALANCE);

        vm.warp(block.timestamp + 1);

        dao = new DAO(governanceToken, _defaultConfig());
        treasury = dao.treasury();

        vm.deal(deployer, TREASURY_ETH);
        vm.prank(deployer);
        (bool success,) = address(treasury).call{value: TREASURY_ETH}("");
        assertTrue(success);

        mockToken = new ERC20Mock();
        mockToken.mint(address(treasury), TREASURY_TOKEN);
    }

    function test_Setup_Sanity() public view {
        uint256 threshold = (INITIAL_SUPPLY * PROPOSAL_THRESHOLD_BPS) / 10_000;
        uint256 quorum = (INITIAL_SUPPLY * QUORUM_BPS) / 10_000;
        uint256 pastTime = block.timestamp - 1;

        assertGe(governanceToken.getPastVotes(alice, pastTime), 0);
        assertGe(ALICE_BALANCE, quorum);
        assertGt(governanceToken.getPastVotes(bob, pastTime), 0);
        assertLt(BOB_BALANCE, threshold);
        assertLt(BOB_BALANCE + CAROL_BALANCE, quorum);
        assertEq(BOB_BALANCE, CAROL_BALANCE);
        assertEq(ALICE_BALANCE, DAVE_BALANCE);
        assertEq(governanceToken.getPastVotes(nonHolder, pastTime), 0);
        assertEq(governanceToken.getPastTotalSupply(pastTime), INITIAL_SUPPLY);

        assertEq(address(treasury).balance, TREASURY_ETH);
        assertEq(mockToken.balanceOf(address(treasury)), TREASURY_TOKEN);
        assertEq(treasury.dao(), address(dao));
        assertEq(dao.proposalCount(), 0);
    }

    function test_Constructor_SetsConfigAndDeploysTreasury() public view {
        (
            uint48 votingDelay,
            uint48 votingPeriod,
            uint48 executionDelay,
            uint48 executionWindow,
            uint16 quorumBps,
            uint16 proposalThresholdBps
        ) = dao.config();

        assertEq(votingDelay, VOTING_DELAY);
        assertEq(votingPeriod, VOTING_PERIOD);
        assertEq(executionDelay, EXECUTION_DELAY);
        assertEq(executionWindow, EXECUTION_WINDOW);
        assertEq(quorumBps, QUORUM_BPS);
        assertEq(proposalThresholdBps, PROPOSAL_THRESHOLD_BPS);
        assertEq(address(dao.token()), address(governanceToken));
        assertEq(treasury.dao(), address(dao));
        assertEq(dao.proposalCount(), 0);
    }

    function test_Constructor_EmitsConfigUpdated() public {
        DAO.Config memory empty;
        address expectedDao = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));

        vm.expectEmit(false, false, false, true, expectedDao);
        emit DAO.ConfigUpdated(empty, _defaultConfig());
        DAO newDao = new DAO(governanceToken, _defaultConfig());

        assertEq(address(newDao), expectedDao);
    }

    function test_Constructor_RevertWhen_TokenIsZeroAddress() public {
        vm.expectRevert(DAO.ZeroAddress.selector);
        new DAO(GovernanceToken(address(0)), _defaultConfig());
    }

    function test_Constructor_RevertWhen_VotingDelayOutOfRange() public {
        DAO.Config memory c = _defaultConfig();

        c.votingDelay = dao.VOTING_DELAY_MIN() - 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);

        c.votingDelay = dao.VOTING_DELAY_MAX() + 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);
    }

    function test_Constructor_RevertWhen_VotingPeriodOutOfRange() public {
        DAO.Config memory c = _defaultConfig();

        c.votingPeriod = dao.VOTING_PERIOD_MIN() - 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);

        c.votingPeriod = dao.VOTING_PERIOD_MAX() + 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);
    }

    function test_Constructor_RevertWhen_ExecutionWindowOutOfRange() public {
        DAO.Config memory c = _defaultConfig();

        c.executionWindow = dao.EXECUTION_WINDOW_MIN() - 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);

        c.executionWindow = dao.EXECUTION_WINDOW_MAX() + 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);
    }

    function test_Constructor_RevertWhen_QuorumBpsOutOfRange() public {
        DAO.Config memory c = _defaultConfig();

        c.quorumBps = dao.QUORUM_BPS_MIN() - 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);

        c.quorumBps = dao.QUORUM_BPS_MAX() + 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);
    }

    function test_Constructor_RevertWhen_ProposalThresholdBpsOutOfRange() public {
        DAO.Config memory c = _defaultConfig();

        c.proposalThresholdBps = dao.PROPOSAL_THRESHOLD_BPS_MIN() - 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);

        c.proposalThresholdBps = dao.PROPOSAL_THRESHOLD_BPS_MAX() + 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);
    }

    function _defaultConfig() internal pure returns (DAO.Config memory) {
        return DAO.Config({
            votingDelay: VOTING_DELAY,
            votingPeriod: VOTING_PERIOD,
            executionDelay: EXECUTION_DELAY,
            executionWindow: EXECUTION_WINDOW,
            quorumBps: QUORUM_BPS,
            proposalThresholdBps: PROPOSAL_THRESHOLD_BPS
        });
    }

    function _fundAndSelfDelegate(address user_, uint256 amount) internal {
        vm.prank(deployer);
        governanceToken.transfer(user_, amount);
        vm.prank(user_);
        governanceToken.delegate(user_);
    }
}
