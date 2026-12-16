// SPDX-License-Identifier: MIT

pragma solidity 0.8.34;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {GovernanceToken} from "./GovernanceToken.sol";
import {Treasury} from "./Treasury.sol";

/**
 * @title DAO
 * @dev Token-weighted governance that controls a Treasury and its own config
 */
contract DAO is ReentrancyGuard {
    /**
     * @dev Kind of action a proposal executes
     *      Spend payload: abi.encode(asset, to, amount), asset == address(0) for ETH
     *      UpdateConfig payload: abi.encode(Config)
     */
    enum Action {
        Spend,
        UpdateConfig
    }

    /// @dev Proposal lifecycle state
    enum ProposalState {
        Pending,
        Active,
        Defeated,
        Queued,
        Executable,
        Executed,
        Expired,
        Canceled
    }

    /// @dev Governance parameters. Durations in seconds, shares in basis points
    struct Config {
        uint48 votingDelay;
        uint48 votingPeriod;
        uint48 executionDelay;
        uint48 executionWindow;
        uint16 quorumBps;
        uint16 proposalThresholdBps; // share of past total supply required to propose, in basis points
    }

    /**
     * @dev Proposal data. Timeline and quorumBps are fixed at creation
     *      configHash is the hash of config at creation, zero for Spend
     */
    struct Proposal {
        address proposer;
        Action action;
        uint48 snapshot; // voting opens after snapshot
        uint48 endTime;
        uint48 eta;
        uint48 expiry;
        uint16 quorumBps;
        bool executed;
        bool canceled;
        uint256 forVotes;
        uint256 againstVotes;
        bytes payload;
        bytes32 configHash;
    }

    /// @dev Governance token used for voting power
    GovernanceToken public immutable token;

    /// @dev Treasury deployed and controlled by this DAO
    Treasury public immutable treasury;

    /// @dev Current governance config
    Config public config;

    /// @dev Number of proposals created, also the last proposal id
    uint256 public proposalCount;

    /// @dev Proposals by id
    mapping(uint256 => Proposal) internal _proposals;

    /// @dev Whether an account has voted on a proposal
    mapping(uint256 => mapping(address => bool)) public hasVoted;

    /// @dev Minimum votingDelay
    uint48 public constant VOTING_DELAY_MIN = 1 hours;

    /// @dev Maximum votingDelay
    uint48 public constant VOTING_DELAY_MAX = 14 days;

    /// @dev Minimum votingPeriod
    uint48 public constant VOTING_PERIOD_MIN = 1 days;

    /// @dev Maximum votingPeriod
    uint48 public constant VOTING_PERIOD_MAX = 30 days;

    /// @dev Minimum executionDelay
    uint48 public constant EXECUTION_DELAY_MIN = 1 days;

    /// @dev Maximum executionDelay
    uint48 public constant EXECUTION_DELAY_MAX = 30 days;

    /// @dev Minimum executionWindow
    uint48 public constant EXECUTION_WINDOW_MIN = 1 days;

    /// @dev Maximum executionWindow
    uint48 public constant EXECUTION_WINDOW_MAX = 30 days;

    /// @dev Minimum quorumBps
    uint16 public constant QUORUM_BPS_MIN = 200;

    /// @dev Maximum quorumBps
    uint16 public constant QUORUM_BPS_MAX = 2_000;

    /// @dev Minimum proposalThresholdBps
    uint16 public constant PROPOSAL_THRESHOLD_BPS_MIN = 1; // 0.01%

    /// @dev Maximum proposalThresholdBps
    uint16 public constant PROPOSAL_THRESHOLD_BPS_MAX = 100; // 1%

    /// @dev Basis points denominator (100%)
    uint256 private constant BPS_DENOMINATOR = 10_000;

    /**
     * @dev Thrown when the proposer has less voting power than the threshold, or none
     * @param votes Proposer votes before the current timestamp
     * @param threshold Required votes
     */
    error BelowProposalThreshold(uint256 votes, uint256 threshold);

    /// @dev Thrown when the payload has the wrong length or invalid values for its action
    error InvalidPayload();

    /// @dev Thrown when a config value is out of its MIN_ / MAX_ bounds
    error InvalidConfig();

    /// @dev Thrown when voting on a Pending proposal
    error VotingNotStarted();

    /// @dev Thrown when voting on a proposal that is not Active
    error VotingClosed();

    /// @dev Thrown when the caller already voted on the proposal
    error AlreadyVoted();

    /// @dev Thrown when the caller had no votes at the proposal snapshot
    error NoVotingPower();

    /**
     * @dev Thrown when executing a proposal that is not Executable
     * @param id Proposal id
     * @param current Current proposal state
     */
    error ProposalNotExecutable(uint256 id, ProposalState current);

    /// @dev Thrown when a caller other than the proposer tries to cancel
    error NotProposer();

    /// @dev Thrown when canceling a proposal that is not Pending
    error ProposalNotPending();

    /**
     * @dev Thrown when the proposal id does not exist
     * @param id Proposal id
     */
    error ProposalNotFound(uint256 id);

    /// @dev Thrown when a zero address is provided where a real address is required
    error ZeroAddress();

    /**
     * @dev Thrown when the config changed since this UpdateConfig proposal was created
     * @param id Proposal id
     */
    error StaleConfig(uint256 id);

    /**
     * @dev Emitted when a proposal is created
     * @param id Proposal id
     * @param proposer Proposal creator
     * @param action Proposal action
     * @param payload Encoded action arguments
     * @param snapshot Votes are measured at this timestamp
     * @param endTime Last timestamp to vote
     * @param eta First timestamp to execute
     * @param expiry Last timestamp to execute
     */
    event ProposalCreated(
        uint256 indexed id,
        address indexed proposer,
        Action action,
        bytes payload,
        uint48 snapshot,
        uint48 endTime,
        uint48 eta,
        uint48 expiry
    );

    /**
     * @dev Emitted when a vote is cast
     * @param id Proposal id
     * @param voter Voter address
     * @param vote True for, false against
     * @param votes Voting weight at the snapshot
     */
    event VoteCast(uint256 indexed id, address indexed voter, bool vote, uint256 votes);

    /**
     * @dev Emitted when a proposal is executed, before its action runs
     * @param id Proposal id
     * @param executor Caller of execute
     * @param action Executed action
     */
    event ProposalExecuted(uint256 indexed id, address indexed executor, Action action);

    /**
     * @dev Emitted when a proposal is canceled
     * @param id Proposal id
     */
    event ProposalCanceled(uint256 indexed id);

    /**
     * @dev Emitted when the config is set, in the constructor and by UpdateConfig
     * @param previous Config before the update (zero in the constructor)
     * @param current New config
     */
    event ConfigUpdated(Config previous, Config current);

    /**
     * @dev Deploys the Treasury and sets the initial config
     * @param token_ Governance token
     * @param config_ Initial config
     */
    constructor(GovernanceToken token_, Config memory config_) {
        if (address(token_) == address(0)) revert ZeroAddress();
        treasury = new Treasury();
        token = token_;
        _setConfig(config_);
    }

    /**
     * @dev Creates a proposal. Proposer votes and threshold are measured at now - 1
     * @param action Proposal action
     * @param payload Encoded action arguments
     * @return id New proposal id
     */
    function propose(Action action, bytes calldata payload) external returns (uint256 id) {
        // Threshold : only votes held before this timestamp count (block same-block flash loans)
        uint48 currentTime = token.clock();
        uint256 votes = token.getPastVotes(msg.sender, currentTime - 1);

        // Measure supply at the same point as the proposer's votes so both are flash-loan resistant
        uint256 pastSupply = token.getPastTotalSupply(currentTime - 1);
        uint256 threshold = (pastSupply * config.proposalThresholdBps) / BPS_DENOMINATOR;

        // Rounding can push the threshold to 0 on a tiny supply: still require some voting power
        if (votes == 0 || votes < threshold) revert BelowProposalThreshold(votes, threshold);

        // Validate the payload for the given action
        _validatePayload(action, payload);

        // Store the proposal with its own fixed values
        Config memory c = config;
        id = ++proposalCount;
        uint48 snapshot = currentTime + c.votingDelay;
        uint48 endTime = snapshot + c.votingPeriod;
        uint48 eta = endTime + c.executionDelay;
        uint48 expiry = eta + c.executionWindow;
        _proposals[id] = Proposal({
            proposer: msg.sender,
            action: action,
            payload: payload,
            snapshot: snapshot,
            endTime: endTime,
            eta: eta,
            expiry: expiry,
            quorumBps: c.quorumBps,
            executed: false,
            canceled: false,
            forVotes: 0,
            againstVotes: 0,
            configHash: action == Action.UpdateConfig ? keccak256(abi.encode(config)) : bytes32(0)
        });

        emit ProposalCreated(id, msg.sender, action, payload, snapshot, endTime, eta, expiry);
    }

    /**
     * @dev Casts the caller's vote on an active proposal
     * @param id Proposal id
     * @param support True for vote for, false to vote against
     */
    function castVote(uint256 id, bool support) external {
        ProposalState proposalState = state(id);
        if (proposalState == ProposalState.Pending) revert VotingNotStarted();
        if (proposalState != ProposalState.Active) revert VotingClosed();

        if (hasVoted[id][msg.sender]) revert AlreadyVoted();

        Proposal storage proposal = _proposals[id];
        // Active implies clock() > snapshot, so getPastVotes never hits the future-lookup revert
        uint256 weight = token.getPastVotes(msg.sender, proposal.snapshot);
        if (weight == 0) revert NoVotingPower();

        hasVoted[id][msg.sender] = true;
        if (support) {
            proposal.forVotes += weight;
        } else {
            proposal.againstVotes += weight;
        }

        emit VoteCast(id, msg.sender, support, weight);
    }

    /**
     * @dev Executes a proposal that is in the Executable window (eta <= now <= expiry)
     *      Marks executed and emits before the external call (CEI), and is nonReentrant
     * @param id Proposal id
     */
    function execute(uint256 id) external nonReentrant {
        ProposalState current = state(id);
        if (current != ProposalState.Executable) revert ProposalNotExecutable(id, current);

        Proposal storage proposal = _proposals[id];
        proposal.executed = true;
        Action action = proposal.action;
        emit ProposalExecuted(id, msg.sender, action);

        bytes memory payload = proposal.payload;
        if (action == Action.Spend) {
            (address asset, address to, uint256 amount) = abi.decode(payload, (address, address, uint256));
            treasury.spend(asset, to, amount);
        } else {
            if (keccak256(abi.encode(config)) != proposal.configHash) revert StaleConfig(id);
            _setConfig(abi.decode(payload, (Config)));
        }
    }

    /**
     * @dev Cancels a proposal before voting starts
     *      Only proposer can cancel
     * @param id Proposal id
     */
    function cancel(uint256 id) external {
        if (state(id) != ProposalState.Pending) revert ProposalNotPending();

        Proposal storage proposal = _proposals[id];
        if (msg.sender != proposal.proposer) revert NotProposer();

        proposal.canceled = true;
        emit ProposalCanceled(id);
    }

    /**
     * @dev Returns the current state of a proposal
     * @param id Proposal id
     * @return Current proposal state
     */
    function state(uint256 id) public view returns (ProposalState) {
        Proposal storage proposal = _proposals[id];
        if (proposal.snapshot == 0) revert ProposalNotFound(id);
        if (proposal.canceled) return ProposalState.Canceled;
        if (proposal.executed) return ProposalState.Executed;

        uint48 currentTime = token.clock();
        if (currentTime <= proposal.snapshot) return ProposalState.Pending;
        if (currentTime <= proposal.endTime) return ProposalState.Active;
        if (!_succeeded(proposal)) return ProposalState.Defeated;
        if (currentTime < proposal.eta) return ProposalState.Queued;
        if (currentTime <= proposal.expiry) return ProposalState.Executable;
        return ProposalState.Expired;
    }

    /**
     * @dev Returns the stored proposal. Unknown ids return an empty struct
     * @param id Proposal id
     * @return Proposal data
     */
    function getProposal(uint256 id) external view returns (Proposal memory) {
        return _proposals[id];
    }

    /**
     * @dev Validates and stores a new config
     * @param c Config
     */
    function _setConfig(Config memory c) internal {
        _validateConfig(c);

        Config memory previous = config;
        config = c;

        emit ConfigUpdated(previous, c);
    }

    /**
     * @dev Reverts with InvalidConfig if any value is out of bounds
     * @param c Config
     */
    function _validateConfig(Config memory c) internal pure {
        if (
            c.proposalThresholdBps < PROPOSAL_THRESHOLD_BPS_MIN || c.proposalThresholdBps > PROPOSAL_THRESHOLD_BPS_MAX
                || c.quorumBps < QUORUM_BPS_MIN || c.quorumBps > QUORUM_BPS_MAX
                || c.executionWindow < EXECUTION_WINDOW_MIN || c.executionWindow > EXECUTION_WINDOW_MAX
                || c.executionDelay < EXECUTION_DELAY_MIN || c.executionDelay > EXECUTION_DELAY_MAX
                || c.votingPeriod < VOTING_PERIOD_MIN || c.votingPeriod > VOTING_PERIOD_MAX
                || c.votingDelay < VOTING_DELAY_MIN || c.votingDelay > VOTING_DELAY_MAX
        ) {
            revert InvalidConfig();
        }
    }

    /**
     * @dev Quorum counts participation: forVotes + againstVotes must reach quorumBps of the
     *      total supply at snapshot. Then forVotes must be greater than againstVotes (ties fail)
     * @param p Proposal
     * @return True if the proposal succeeded
     */
    function _succeeded(Proposal storage p) internal view returns (bool) {
        uint256 quorum = (token.getPastTotalSupply(p.snapshot) * p.quorumBps) / BPS_DENOMINATOR;
        return p.forVotes + p.againstVotes >= quorum && p.forVotes > p.againstVotes;
    }

    /**
     * @dev Reverts with InvalidPayload if the payload does not match the action
     *      Spend: 96 bytes, non-zero to and amount. UpdateConfig: 192 bytes and a valid Config
     * @param action Proposal action
     * @param payload Encoded action arguments
     */
    function _validatePayload(Action action, bytes calldata payload) internal pure {
        if (action == Action.Spend) {
            if (payload.length != 96) revert InvalidPayload();
            (, address to, uint256 amount) = abi.decode(payload, (address, address, uint256));
            if (to == address(0) || amount == 0) revert InvalidPayload();
        } else {
            if (payload.length != 192) revert InvalidPayload();
            _validateConfig(abi.decode(payload, (Config)));
        }
    }
}
