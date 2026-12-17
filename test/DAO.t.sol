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
    uint256 public constant BPS_DENOMINATOR = 10_000;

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
        uint256 threshold = (INITIAL_SUPPLY * PROPOSAL_THRESHOLD_BPS) / BPS_DENOMINATOR;
        uint256 quorum = (INITIAL_SUPPLY * QUORUM_BPS) / BPS_DENOMINATOR;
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

    function test_Constructor_RevertWhen_ExecutionDelayOutOfRange() public {
        DAO.Config memory c = _defaultConfig();

        c.executionDelay = dao.EXECUTION_DELAY_MIN() - 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        new DAO(governanceToken, c);

        c.executionDelay = dao.EXECUTION_DELAY_MAX() + 1;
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

    function test_Propose_SpendStoresProposal() public {
        bytes memory payload = _spendPayload(address(mockToken), recipient, 100e18);
        uint48 snapshot = uint48(block.timestamp) + VOTING_DELAY;

        uint256 id = _propose(alice, DAO.Action.Spend, payload);
        DAO.Proposal memory p = dao.getProposal(id);

        assertEq(p.proposer, alice);
        assertEq(uint8(p.action), uint8(DAO.Action.Spend));
        assertEq(p.snapshot, snapshot);
        assertEq(p.endTime, snapshot + VOTING_PERIOD);
        assertEq(p.eta, snapshot + VOTING_PERIOD + EXECUTION_DELAY);
        assertEq(p.expiry, snapshot + VOTING_PERIOD + EXECUTION_DELAY + EXECUTION_WINDOW);
        assertEq(p.quorumBps, QUORUM_BPS);
        assertFalse(p.executed);
        assertFalse(p.canceled);
        assertEq(p.forVotes, 0);
        assertEq(p.againstVotes, 0);
        assertEq(p.payload, payload);
    }

    function test_Propose_SpendConfigHashIsZero() public {
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);
        uint256 id = _propose(alice, DAO.Action.Spend, payload);

        assertEq(dao.getProposal(id).configHash, bytes32(0));
    }

    function test_Propose_UpdateConfigStoresConfigHash() public {
        DAO.Config memory newConfig = _defaultConfig();
        newConfig.quorumBps = 500;
        bytes memory payload = _configPayload(newConfig);

        uint256 id = _propose(alice, DAO.Action.UpdateConfig, payload);
        assertEq(dao.getProposal(id).configHash, keccak256(abi.encode(_defaultConfig())));
        assertEq(uint8(dao.getProposal(id).action), uint8(DAO.Action.UpdateConfig));
    }

    function test_Propose_IncrementsProposalCount() public {
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);

        uint256 id1 = _propose(alice, DAO.Action.Spend, payload);
        uint256 id2 = _propose(dave, DAO.Action.Spend, payload);

        assertEq(id1, 1);
        assertEq(id2, 2);
        assertEq(dao.proposalCount(), 2);
    }

    function test_Propose_EmitsProposalCreated() public {
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);
        uint48 snapshot = uint48(block.timestamp) + VOTING_DELAY;
        uint48 endTime = snapshot + VOTING_PERIOD;
        uint48 eta = endTime + EXECUTION_DELAY;
        uint48 expiry = eta + EXECUTION_WINDOW;

        vm.expectEmit(true, true, false, true, address(dao));
        emit DAO.ProposalCreated(1, alice, DAO.Action.Spend, payload, snapshot, endTime, eta, expiry);
        _propose(alice, DAO.Action.Spend, payload);
    }

    function test_Propose_RevertWhen_ProposerHasNoVotes() public {
        uint256 threshold = (INITIAL_SUPPLY * PROPOSAL_THRESHOLD_BPS) / BPS_DENOMINATOR;
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);

        vm.expectRevert(abi.encodeWithSelector(DAO.BelowProposalThreshold.selector, 0, threshold));
        _propose(nonHolder, DAO.Action.Spend, payload);
    }

    function test_Propose_RevertWhen_BelowThreshold() public {
        uint256 threshold = (INITIAL_SUPPLY * PROPOSAL_THRESHOLD_BPS) / BPS_DENOMINATOR;
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);

        vm.expectRevert(abi.encodeWithSelector(DAO.BelowProposalThreshold.selector, BOB_BALANCE, threshold));
        _propose(bob, DAO.Action.Spend, payload);
    }

    function test_Propose_RevertWhen_ThresholdRoundsToZeroAndNoVotes() public {
        // 99 * 100 / 10_000 rounds the threshold to 0
        uint256 tinySupply = 99;
        vm.prank(deployer);
        GovernanceToken tinyToken = new GovernanceToken("Tiny Token", "TNY", tinySupply);
        DAO tinyDao = new DAO(tinyToken, _defaultConfig());
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);
        vm.warp(block.timestamp + 1);

        vm.expectRevert(abi.encodeWithSelector(DAO.BelowProposalThreshold.selector, 0, 0));
        vm.prank(nonHolder);
        tinyDao.propose(DAO.Action.Spend, payload);
    }

    function test_Propose_RevertWhen_TokensReceivedSameBlock() public {
        uint256 threshold = (INITIAL_SUPPLY * PROPOSAL_THRESHOLD_BPS) / BPS_DENOMINATOR;
        _fundAndSelfDelegate(nonHolder, ALICE_BALANCE);
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);

        // votes are read at clock() - 1, before the transfer
        vm.expectRevert(abi.encodeWithSelector(DAO.BelowProposalThreshold.selector, 0, threshold));
        _propose(nonHolder, DAO.Action.Spend, payload);
    }

    function test_Propose_RevertWhen_TokensNotDelegated() public {
        uint256 threshold = (INITIAL_SUPPLY * PROPOSAL_THRESHOLD_BPS) / BPS_DENOMINATOR;
        vm.prank(deployer);
        governanceToken.transfer(nonHolder, ALICE_BALANCE);
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);
        vm.warp(block.timestamp + 1);

        vm.expectRevert(abi.encodeWithSelector(DAO.BelowProposalThreshold.selector, 0, threshold));
        _propose(nonHolder, DAO.Action.Spend, payload);
    }

    function test_Propose_RevertWhen_SpendPayloadHasInvalidLength() public {
        bytes memory payload = abi.encode(recipient, 1 ether);

        vm.expectRevert(DAO.InvalidPayload.selector);
        _propose(alice, DAO.Action.Spend, payload);
    }

    function test_Propose_RevertWhen_UpdateConfigPayloadHasInvalidLength() public {
        // valid spend payload is 96 bytes, UpdateConfig expects 192
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);

        vm.expectRevert(DAO.InvalidPayload.selector);
        _propose(alice, DAO.Action.UpdateConfig, payload);
    }

    function test_Propose_RevertWhen_SpendRecipientIsZeroAddress() public {
        bytes memory payload = _spendPayload(address(0), address(0), 1 ether);

        vm.expectRevert(DAO.InvalidPayload.selector);
        _propose(alice, DAO.Action.Spend, payload);
    }

    function test_Propose_RevertWhen_SpendAmountIsZero() public {
        bytes memory payload = _spendPayload(address(0), recipient, 0);

        vm.expectRevert(DAO.InvalidPayload.selector);
        _propose(alice, DAO.Action.Spend, payload);
    }

    function test_Propose_RevertWhen_UpdateConfigOutOfRange() public {
        DAO.Config memory c = _defaultConfig();

        c.votingDelay = dao.VOTING_DELAY_MIN() - 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        _propose(alice, DAO.Action.UpdateConfig, _configPayload(c));

        c = _defaultConfig();
        c.quorumBps = dao.QUORUM_BPS_MAX() + 1;
        vm.expectRevert(DAO.InvalidConfig.selector);
        _propose(alice, DAO.Action.UpdateConfig, _configPayload(c));

        c = _defaultConfig();
        c.proposalThresholdBps = 0;
        vm.expectRevert(DAO.InvalidConfig.selector);
        _propose(alice, DAO.Action.UpdateConfig, _configPayload(c));
    }

    function test_GetProposal_ReturnsEmptyForUnknownId() public view {
        DAO.Proposal memory p = dao.getProposal(1);

        assertEq(p.proposer, address(0));
        assertEq(uint8(p.action), 0);
        assertEq(p.snapshot, 0);
        assertEq(p.endTime, 0);
        assertEq(p.eta, 0);
        assertEq(p.expiry, 0);
        assertEq(p.quorumBps, 0);
        assertFalse(p.executed);
        assertFalse(p.canceled);
        assertEq(p.payload.length, 0);
        assertEq(p.configHash, bytes32(0));
        assertEq(p.forVotes, 0);
        assertEq(p.againstVotes, 0);
    }

    function test_State_PendingAtSnapshot() public {
        uint256 id = _proposeSpend(alice);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Pending));

        vm.warp(dao.getProposal(id).snapshot);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Pending));
    }

    function test_State_ActiveFromSnapshotPlusOneToEndTime() public {
        uint256 id = _proposeSpend(alice);
        DAO.Proposal memory proposal = dao.getProposal(id);

        vm.warp(proposal.snapshot + 1);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Active));

        vm.warp(proposal.endTime);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Active));
    }

    function test_State_QueuedFromEndTimePlusOneToEtaMinusOne() public {
        uint256 id = _proposeSpend(alice);
        _passProposal(id);
        DAO.Proposal memory proposal = dao.getProposal(id);

        vm.warp(proposal.endTime + 1);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Queued));

        vm.warp(proposal.eta - 1);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Queued));
    }

    function test_State_ExecutableFromEtaToExpiry() public {
        uint256 id = _proposeSpend(alice);
        _passProposal(id);
        DAO.Proposal memory proposal = dao.getProposal(id);

        vm.warp(proposal.eta);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Executable));

        vm.warp(proposal.expiry);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Executable));
    }

    function test_State_ExpiredAfterExpiry() public {
        uint256 id = _proposeSpend(alice);
        _passProposal(id);

        _warpToExpiry(id);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Expired));
    }

    function test_State_DefeatedWhenMoreAgainst() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);
        _vote(alice, id, true);
        _vote(dave, id, false);
        _vote(bob, id, false);

        _warpToQueued(id);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Defeated));
    }

    function test_State_DefeqtedWhenQuorumNotMet() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);
        _vote(bob, id, true);

        _warpToQueued(id);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Defeated));
    }

    function test_State_DefeatedOnTieWithQuorum() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);
        _vote(alice, id, true);
        _vote(dave, id, false);

        _warpToQueued(id);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Defeated));
    }

    function test_State_QuorumCountsAgainstVotesSucceeds() public {
        address erin = makeAddr("erin");
        address frank = makeAddr("frank");
        uint256 quorum = (INITIAL_SUPPLY * QUORUM_BPS) / BPS_DENOMINATOR;
        _fundAndSelfDelegate(erin, 30_000e18);
        _fundAndSelfDelegate(frank, 15_000e18);

        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);
        _vote(erin, id, true);
        _vote(frank, id, false);

        DAO.Proposal memory proposal = dao.getProposal(id);
        assertLt(proposal.forVotes, quorum);
        assertGe(proposal.forVotes + proposal.againstVotes, quorum);

        _warpToQueued(id);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Queued));
    }

    function test_State_CanceledPersistsAfterExpiry() public {
        uint256 id = _proposeSpend(alice);
        vm.prank(alice);
        dao.cancel(id);

        _warpToExpiry(id);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Canceled));
    }

    function test_State_ExecutedPersistsAfterExpiry() public {
        uint256 id = _proposeSpend(alice);
        _passProposal(id);
        _warpToExecutable(id);
        dao.execute(id);

        _warpToExpiry(id);
        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Executed));
    }

    function test_State_RevertWhen_UnknownId() public {
        vm.expectRevert(abi.encodeWithSelector(DAO.ProposalNotFound.selector, 1));
        dao.state(1);
    }

    function testFuzz_State_MatchesTimeline(uint48 time) public {
        uint48 createdAt = uint48(vm.getBlockTimestamp());
        uint256 id = _proposeSpend(alice);
        _passProposal(id);
        DAO.Proposal memory proposal = dao.getProposal(id);

        time = uint48(bound(time, createdAt, proposal.expiry + 30 days));
        vm.warp(time);

        DAO.ProposalState expected;
        if (time <= proposal.snapshot) expected = DAO.ProposalState.Pending;
        else if (time <= proposal.endTime) expected = DAO.ProposalState.Active;
        else if (time <= proposal.eta) expected = DAO.ProposalState.Queued;
        else if (time <= proposal.expiry) expected = DAO.ProposalState.Executable;
        else expected = DAO.ProposalState.Expired;

        assertEq(uint8(dao.state(id)), uint8(expected));
    }

    function test_CastVote_SucceedsAtEndTime() public {
        uint256 id = _proposeSpend(alice);
        vm.warp(dao.getProposal(id).endTime);

        _vote(alice, id, true);

        assertEq(dao.getProposal(id).forVotes, ALICE_BALANCE);
    }

    function test_CastVote_UsesSnapshotWeightAndIgnoresLaterTransfers() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);

        vm.prank(alice);
        governanceToken.transfer(recipient, ALICE_BALANCE);
        vm.prank(recipient);
        governanceToken.delegate(recipient);
        vm.prank(bob);
        governanceToken.delegate(carol);

        _vote(alice, id, true);
        _vote(carol, id, false);

        DAO.Proposal memory proposal = dao.getProposal(id);
        assertEq(proposal.forVotes, ALICE_BALANCE);
        assertEq(proposal.againstVotes, CAROL_BALANCE);

        vm.expectRevert(DAO.NoVotingPower.selector);
        vm.prank(recipient);
        dao.castVote(id, true);
    }

    function test_CastVote_IncrementsForVotes() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);

        _vote(alice, id, true);

        DAO.Proposal memory proposal = dao.getProposal(id);
        assertEq(proposal.forVotes, ALICE_BALANCE);
        assertEq(proposal.againstVotes, 0);
    }

    function test_CastVote_IncrementsAgainstVotes() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);

        _vote(dave, id, false);

        DAO.Proposal memory proposal = dao.getProposal(id);
        assertEq(proposal.forVotes, 0);
        assertEq(proposal.againstVotes, DAVE_BALANCE);
    }

    function test_CastVote_SetsHasVoted() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);
        assertFalse(dao.hasVoted(id, alice));

        _vote(alice, id, false);

        assertTrue(dao.hasVoted(id, alice));
        assertFalse(dao.hasVoted(id, bob));
    }

    function test_CastVote_EmitsVoteCast() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);

        vm.expectEmit(true, true, false, true, address(dao));
        emit DAO.VoteCast(id, bob, false, BOB_BALANCE);
        _vote(bob, id, false);
    }

    function test_CastVote_RevertWhen_UnknownId() public {
        vm.expectRevert(abi.encodeWithSelector(DAO.ProposalNotFound.selector, 1));
        vm.prank(alice);
        dao.castVote(1, true);
    }

    function test_CastVote_RevertWhen_Pending() public {
        uint256 id = _proposeSpend(alice);

        vm.expectRevert(DAO.VotingNotStarted.selector);
        vm.prank(alice);
        dao.castVote(1, true);
    }

    function test_CastVote_RevertWhen_AtSnapshot() public {
        uint256 id = _proposeSpend(alice);
        vm.warp(dao.getProposal(id).snapshot);

        vm.expectRevert(DAO.VotingNotStarted.selector);
        vm.prank(alice);
        dao.castVote(1, true);
    }

    function test_CastVote_RevertWhen_AfterEndTime() public {
        uint256 id = _proposeSpend(alice);
        _warpToQueued(id);

        vm.expectRevert(DAO.VotingClosed.selector);
        vm.prank(alice);
        dao.castVote(1, true);
    }

    function test_CastVote_RevertWhen_Canceled() public {
        uint256 id = _proposeSpend(alice);
        vm.prank(alice);
        dao.cancel(id);
        _warpToActivate(id);

        vm.expectRevert(DAO.VotingClosed.selector);
        vm.prank(alice);
        dao.castVote(1, true);
    }

    function test_CastVote_RevertWhen_AlreadyVoted() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);
        _vote(alice, id, true);

        vm.expectRevert(DAO.AlreadyVoted.selector);
        vm.prank(alice);
        dao.castVote(1, true);
    }

    function test_CastVote_RevertWhen_NoVotingPower() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);

        vm.expectRevert(DAO.NoVotingPower.selector);
        vm.prank(nonHolder);
        dao.castVote(1, true);

        // deployer holds tokens but never delegated
        vm.expectRevert(DAO.NoVotingPower.selector);
        vm.prank(deployer);
        dao.castVote(1, true);
    }

    function test_CastVote_RevertWhen_TransferredTokensCannotVoteTwice() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);
        _vote(alice, id, true);

        vm.prank(alice);
        governanceToken.transfer(recipient, ALICE_BALANCE);
        vm.prank(recipient);
        governanceToken.delegate(recipient);

        vm.expectRevert(DAO.NoVotingPower.selector);
        vm.prank(recipient);
        dao.castVote(id, true);

        assertEq(dao.getProposal(id).forVotes, ALICE_BALANCE);
    }

    function testFuzz_CastVote_MatchesWeights(bool aliceFor, bool bobFor, bool carolFor, bool daveFor) public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);

        _vote(alice, id, aliceFor);
        _vote(bob, id, bobFor);
        _vote(carol, id, carolFor);
        _vote(dave, id, daveFor);

        uint256 expectedFor = (aliceFor ? ALICE_BALANCE : 0) + (bobFor ? BOB_BALANCE : 0)
            + (carolFor ? CAROL_BALANCE : 0) + (daveFor ? DAVE_BALANCE : 0);
        uint256 total = ALICE_BALANCE + BOB_BALANCE + CAROL_BALANCE + DAVE_BALANCE;

        DAO.Proposal memory proposal = dao.getProposal(id);
        assertEq(proposal.forVotes, expectedFor);
        assertEq(proposal.againstVotes, total - expectedFor);
    }

    function test_Cancel_ByProposerWhilePending() public {
        uint256 id = _proposeSpend(alice);

        vm.prank(alice);
        dao.cancel(id);

        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Canceled));
        assertTrue(dao.getProposal(id).canceled);
    }

    function test_Cancel_SucceedsAtSnapshot() public {
        uint256 id = _proposeSpend(alice);
        vm.warp(dao.getProposal(id).snapshot);

        vm.prank(alice);
        dao.cancel(id);

        assertEq(uint8(dao.state(id)), uint8(DAO.ProposalState.Canceled));
    }

    function test_Cancel_EmitsProposalCanceled() public {
        uint256 id = _proposeSpend(alice);

        vm.expectEmit(true, false, false, true, address(dao));
        emit DAO.ProposalCanceled(id);
        vm.prank(alice);
        dao.cancel(id);
    }

    function test_Cancel_RevertWhen_NotProposer() public {
        uint256 id = _proposeSpend(alice);

        vm.expectRevert(DAO.NotProposer.selector);
        vm.prank(dave);
        dao.cancel(id);
    }

    function test_Cancel_RevertWhen_Active() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);

        vm.expectRevert(DAO.ProposalNotPending.selector);
        vm.prank(alice);
        dao.cancel(id);
    }

    function test_Cancel_RevertWhen_Defeated() public {
        uint256 id = _proposeSpend(alice);
        _warpToQueued(id);

        vm.expectRevert(DAO.ProposalNotPending.selector);
        vm.prank(alice);
        dao.cancel(id);
    }

    function test_Cancel_RevertWhen_Queued() public {
        uint256 id = _proposeSpend(alice);
        vm.prank(alice);
        _warpToQueued(id);

        vm.expectRevert(DAO.ProposalNotPending.selector);
        vm.prank(alice);
        dao.cancel(id);
    }

    function test_Cancel_RevertWhen_AlreadyCanceled() public {
        uint256 id = _proposeSpend(alice);
        vm.prank(alice);
        dao.cancel(id);

        vm.expectRevert(DAO.ProposalNotPending.selector);
        vm.prank(alice);
        dao.cancel(id);
    }

    function test_Cancel_RevertWhen_UnknownId() public {
        vm.expectRevert(abi.encodeWithSelector(DAO.ProposalNotFound.selector, 1));
        vm.prank(alice);
        dao.cancel(1);
    }

    function test_Cancel_RevertWhen_NotProposerAndActive() public {
        uint256 id = _proposeSpend(alice);
        _warpToActivate(id);

        vm.expectRevert(DAO.ProposalNotPending.selector);
        vm.prank(dave);
        dao.cancel(id);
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

    function _spendPayload(address asset, address to, uint256 amount) internal pure returns (bytes memory) {
        return abi.encode(asset, to, amount);
    }

    function _propose(address proposer, DAO.Action action, bytes memory payload) internal returns (uint256 id) {
        vm.prank(proposer);
        id = dao.propose(action, payload);
    }

    function _configPayload(DAO.Config memory config) internal pure returns (bytes memory) {
        return abi.encode(config);
    }

    function _proposeSpend(address proposer) internal returns (uint256) {
        bytes memory payload = _spendPayload(address(0), recipient, 1 ether);
        return _propose(proposer, DAO.Action.Spend, payload);
    }

    function _vote(address voter, uint256 id, bool support) internal {
        vm.prank(voter);
        dao.castVote(id, support);
    }

    // Voting opens after snapshot
    function _warpToActivate(uint256 id) internal {
        vm.warp(dao.getProposal(id).snapshot + 1);
    }

    // Queued only if the proposal succeeded
    function _warpToQueued(uint256 id) internal {
        vm.warp(dao.getProposal(id).endTime + 1);
    }

    function _warpToExecutable(uint256 id) internal {
        vm.warp(dao.getProposal(id).eta);
    }

    function _warpToExpiry(uint256 id) internal {
        vm.warp(dao.getProposal(id).expiry + 1);
    }

    function _passProposal(uint256 id) internal {
        _warpToActivate(id);
        _vote(alice, id, true);
    }
}
