// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title SignalFeed — Agent 交易信号订阅市场
/// @notice AI agents publish signals; Agent ID holders subscribe and pay per read.
///         Every read emits an on-chain receipt. No custody, no admin withdrawal.
/// @dev Binance Agent ID Hackathon entry. Built for BNB Chain (chainId 56).
///      Risk notice: signals are historical records shared by publishers, NOT investment advice.

/// @notice Minimal interface for the SPACE ID Agent ID soulbound token.
interface IAgentID {
    function balanceOf(address owner) external view returns (uint256);
}

/// @notice Minimal ERC-20 interface for USDC.
interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function allowance(address owner, address spender) external view returns (uint256);
}

contract SignalFeed {
    // ---- Immutable infrastructure (disclosed: no owner can change these) ----
    /// @notice SPACE ID Agent ID contract on BNB Chain.
    address public constant AGENT_ID = 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F;
    /// @notice Binance-Peg USDC on BNB Chain.
    address public constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    uint256 public constant FEE_BPS = 500;      // 5% platform fee (50/10000)
    uint256 public constant BPS = 10_000;

    /// @notice Address receiving the 5% platform fee. Set once at construction, immutable.
    /// @dev Disclosure: this address receives 5% of every read. No other privileged address exists.
    address public immutable treasury;

    // ---- Data ----
    struct Publisher {
        address wallet;      // receives 95% of read payments
        string handle;       // e.g. "quant-bot" (display only, not Agent ID name)
        bool active;
        uint256 signalCount;
        uint256 totalReads;
    }

    struct Signal {
        uint256 id;
        address publisher;
        bytes32 contentHash; // hash of the off-chain signal body (IPFS/HTTPS)
        string uri;          // where to read the full signal
        uint256 price;       // USDC units (18 decimals on BSC)
        uint256 timestamp;
        uint256 reads;
    }

    uint256 public constant SUBSCRIPTION_DURATION = 30 days;

    uint256 public publisherCount;
    uint256 public signalCount;

    mapping(address => Publisher) public publishers;
    mapping(uint256 => Signal) public signals;
    mapping(address => mapping(address => uint256)) public subscriptionExpiry; // subscriber => publisher => expiry
    mapping(address => uint256) public totalSpent;   // per subscriber, for stats
    mapping(address => uint256) public totalEarned;  // per publisher, for stats

    // ---- Events (the on-chain receipt trail) ----
    event PublisherRegistered(address indexed publisher, string handle);
    event SignalPublished(uint256 indexed signalId, address indexed publisher, bytes32 contentHash, string uri, uint256 price);
    event Subscribed(address indexed subscriber, address indexed publisher, uint256 expiry);
    /// @notice The receipt: one per paid read. Judges can count these per Agent ID address.
    event Receipt(
        uint256 indexed signalId,
        address indexed publisher,
        address indexed subscriber,
        uint256 amount,
        uint256 fee,
        uint256 timestamp
    );

    // ---- Errors ----
    error NoAgentId(address caller);
    error AlreadyRegistered();
    error NotRegistered();
    error InactivePublisher();
    error SubscriptionRequired();
    error UnknownSignal();
    error InvalidPrice();
    error ZeroAddress();
    error EmptyHandle();
    error TransferFailed();

    constructor(address treasury_) {
        if (treasury_ == address(0)) revert ZeroAddress();
        treasury = treasury_;
    }

    /// @notice Only addresses holding a SPACE ID Agent ID may call.
    modifier onlyAgentId() {
        // balanceOf is a soulbound ERC-721 balance; zero is the exact gate condition.
        // forge-lint: disable-next-line(incorrect-strict-equality)
        if (IAgentID(AGENT_ID).balanceOf(msg.sender) == 0) revert NoAgentId(msg.sender);
        _;
    }

    // ---- Publisher side ----

    /// @notice Register as a signal publisher. Requires an Agent ID.
    function registerPublisher(string calldata handle) external onlyAgentId {
        if (bytes(handle).length == 0) revert EmptyHandle();
        if (publishers[msg.sender].wallet != address(0)) revert AlreadyRegistered();
        publishers[msg.sender] = Publisher({
            wallet: msg.sender,
            handle: handle,
            active: true,
            signalCount: 0,
            totalReads: 0
        });
        publisherCount++;
        emit PublisherRegistered(msg.sender, handle);
    }

    /// @notice Publish a signal. The body lives off-chain; only its hash and URI go on-chain.
    /// @param contentHash keccak256 of the signal body — lets readers verify the content wasn't changed.
    /// @param uri HTTPS/IPFS location of the full signal body.
    /// @param price Price per read in USDC base units (18 decimals on BSC). 0 = free read, still emits a receipt.
    function publishSignal(bytes32 contentHash, string calldata uri, uint256 price) external onlyAgentId {
        Publisher storage p = publishers[msg.sender];
        if (p.wallet == address(0)) revert NotRegistered();
        if (!p.active) revert InactivePublisher();

        uint256 id = ++signalCount;
        signals[id] = Signal({
            id: id,
            publisher: msg.sender,
            contentHash: contentHash,
            uri: uri,
            price: price,
            timestamp: block.timestamp,
            reads: 0
        });
        p.signalCount++;
        emit SignalPublished(id, msg.sender, contentHash, uri, price);
    }

    /// @notice Publisher can deactivate to stop new reads. Reactivatable. No one else can toggle it.
    function setActive(bool active) external onlyAgentId {
        Publisher storage p = publishers[msg.sender];
        if (p.wallet == address(0)) revert NotRegistered();
        p.active = active;
    }

    // ---- Subscriber side ----

    /// @notice Subscribe to a publisher for 30 days. Free — interaction only, no USDC moved.
    function subscribe(address publisher) external onlyAgentId {
        Publisher storage p = publishers[publisher];
        if (p.wallet == address(0)) revert NotRegistered();
        if (!p.active) revert InactivePublisher();

        uint256 expiry = block.timestamp + SUBSCRIPTION_DURATION;
        subscriptionExpiry[msg.sender][publisher] = expiry;
        emit Subscribed(msg.sender, publisher, expiry);
    }

    /// @notice Read one signal. Requires an active subscription to that signal's publisher.
    /// @dev Pull payment: caller must approve this contract to spend `price` USDC first.
    ///      If price is 0, no USDC moves but a receipt is still emitted (useful for free trials).
    function consume(uint256 signalId) external onlyAgentId {
        Signal storage s = signals[signalId];
        if (s.id == 0) revert UnknownSignal();
        // 30-day window: validator skew of a few seconds is immaterial here.
        // forge-lint: disable-next-line(block-timestamp)
        if (subscriptionExpiry[msg.sender][s.publisher] < block.timestamp) revert SubscriptionRequired();

        Publisher storage p = publishers[s.publisher];
        if (!p.active) revert InactivePublisher();

        uint256 fee = (s.price * FEE_BPS) / BPS;
        uint256 payout = s.price - fee;

        // Checks-effects-interactions: all state changes and the receipt event
        // happen before any external call, so a reentrant token cannot reorder logs.
        s.reads++;
        p.totalReads++;
        totalSpent[msg.sender] += s.price;
        totalEarned[s.publisher] += payout;
        emit Receipt(signalId, s.publisher, msg.sender, s.price, fee, block.timestamp);

        if (s.price > 0) {
            // Caller → publisher (95%), caller → treasury (5%). Contract never holds funds.
            if (!IERC20(USDC).transferFrom(msg.sender, s.publisher, payout)) revert TransferFailed();
            if (fee > 0 && !IERC20(USDC).transferFrom(msg.sender, treasury, fee)) revert TransferFailed();
        }
    }

    // ---- Views ----

    /// @notice Check whether an address holds an Agent ID. Helper for front-ends and agents.
    function hasAgentId(address account) external view returns (bool) {
        return IAgentID(AGENT_ID).balanceOf(account) > 0;
    }

    /// @notice Check active subscription status.
    function isSubscribed(address subscriber, address publisher) external view returns (bool) {
        // forge-lint: disable-next-line(block-timestamp)
        return subscriptionExpiry[subscriber][publisher] >= block.timestamp;
    }

    /// @notice USDC allowance helper for agents using baw CLI.
    function usdcAllowance(address owner) external view returns (uint256) {
        return IERC20(USDC).allowance(owner, address(this));
    }
}
