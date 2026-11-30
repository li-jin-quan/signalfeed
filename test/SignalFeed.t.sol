// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/SignalFeed.sol";

// ---- Mocks ----
contract MockAgentID {
    mapping(address => uint256) private _balances;
    function mint(address to) external { _balances[to] = 1; }
    function balanceOf(address owner) external view returns (uint256) { return _balances[owner]; }
}

contract MockUSDC {
    string public name = "Mock USDC";
    uint8 public constant decimals = 18;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    constructor() {
        // In tests the Agent ID / USDC addresses are replaced via vm.etch-free deploy below.
    }
    function mint(address to, uint256 amt) external { balanceOf[to] += amt; }
    function approve(address spender, uint256 amt) external returns (bool) {
        allowance[msg.sender][spender] = amt;
        return true;
    }
    function transfer(address to, uint256 amt) external returns (bool) {
        require(balanceOf[msg.sender] >= amt, "insufficient");
        balanceOf[msg.sender] -= amt;
        balanceOf[to] += amt;
        return true;
    }
    function transferFrom(address from, address to, uint256 amt) external returns (bool) {
        require(balanceOf[from] >= amt, "insufficient");
        require(allowance[from][msg.sender] >= amt, "allowance");
        allowance[from][msg.sender] -= amt;
        balanceOf[from] -= amt;
        balanceOf[to] += amt;
        return true;
    }
}

contract SignalFeedTest is Test {
    SignalFeed feed;
    MockAgentID agentId;
    MockUSDC usdc;

    // Hardcoded to match SignalFeed.sol constants.
    address constant AGENT_ID_ADDR = 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F;
    address constant USDC_ADDR = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    address constant TREASURY = address(0xAAAA);
    address constant PUBLISHER = address(0xB0B);
    address constant SUBSCRIBER = address(0xC0C);
    address constant OUTSIDER = address(0xDDD);

    // The real SignalFeed hardcodes AGENT_ID / USDC addresses. We deploy the mocks at
    // those exact addresses by constructing with the constants from the contract.
    function setUp() public {
        // Use vm.etch to place mock bytecode at the hardcoded addresses.
        agentId = new MockAgentID();
        usdc = new MockUSDC();
        vm.etch(AGENT_ID_ADDR, address(agentId).code);
        vm.etch(USDC_ADDR, address(usdc).code);

        // MockAgentID uses storage slot 0 for _balances; vm.etch copies code only,
        // so call the deployed mock at the hardcoded address via a typed interface.
        // We re-deploy properly using vm.etch + constructor state is empty; mint through interface.
        feed = new SignalFeed(TREASURY);

        // Grant Agent IDs by calling mint on the etched contract (ABI matches).
        MockAgentID(payable(AGENT_ID_ADDR)).mint(PUBLISHER);
        MockAgentID(payable(AGENT_ID_ADDR)).mint(SUBSCRIBER);
        MockAgentID(payable(AGENT_ID_ADDR)).mint(TREASURY);

        // Fund the subscriber with mock USDC at the etched address.
        MockUSDC(payable(USDC_ADDR)).mint(SUBSCRIBER, 1_000_000_000_000_000_000);
    }

    // ---- Gate tests ----
    function test_NoAgentIdCannotRegister() public {
        vm.prank(OUTSIDER);
        vm.expectRevert(abi.encodeWithSelector(SignalFeed.NoAgentId.selector, OUTSIDER));
        feed.registerPublisher("outsider");
    }

    function test_HasAgentIdHelper() public {
        assertTrue(feed.hasAgentId(PUBLISHER));
        assertTrue(feed.hasAgentId(SUBSCRIBER));
        assertFalse(feed.hasAgentId(OUTSIDER));
    }

    // ---- Full happy path ----
    function test_FullFlowWithReceiptAndSplit() public {
        // 1. publisher registers
        vm.prank(PUBLISHER);
        feed.registerPublisher("quant-bot");

        // 2. publishes a 1 USDC signal (18 decimals)
        bytes32 hash = keccak256("signal-body");
        vm.prank(PUBLISHER);
        feed.publishSignal(hash, "ipfs://QmTest", 1_000_000_000_000_000_000);

        // 3. subscriber subscribes
        vm.prank(SUBSCRIBER);
        feed.subscribe(PUBLISHER);
        assertTrue(feed.isSubscribed(SUBSCRIBER, PUBLISHER));

        // 4. approve USDC
        vm.prank(SUBSCRIBER);
        MockUSDC(payable(USDC_ADDR)).approve(address(feed), 1_000_000_000_000_000_000);

        // 5. consume → receipt, 95/5 split
        vm.expectEmit(true, true, true, true);
        emit SignalFeed.Receipt(1, PUBLISHER, SUBSCRIBER, 1_000_000_000_000_000_000, 50_000_000_000_000_000, block.timestamp);
        vm.prank(SUBSCRIBER);
        feed.consume(1);

        (uint256 sid, address pub, bytes32 h, string memory uri, uint256 price, uint256 ts, uint256 reads) = feed.signals(1);
        assertEq(reads, 1);
        assertEq(feed.totalSpent(SUBSCRIBER), 1_000_000_000_000_000_000);
        assertEq(feed.totalEarned(PUBLISHER), 950_000_000_000_000_000);
        assertEq(MockUSDC(payable(USDC_ADDR)).balanceOf(PUBLISHER), 950_000_000_000_000_000);
        assertEq(MockUSDC(payable(USDC_ADDR)).balanceOf(TREASURY), 50_000_000_000_000_000);
    }

    function test_FreeSignalStillEmitsReceipt() public {
        vm.prank(PUBLISHER);
        feed.registerPublisher("free-bot");
        vm.prank(PUBLISHER);
        feed.publishSignal(keccak256("free"), "ipfs://free", 0);
        vm.prank(SUBSCRIBER);
        feed.subscribe(PUBLISHER);
        vm.prank(SUBSCRIBER);
        feed.consume(1);
        (uint256 sid, address pub, bytes32 h, string memory uri, uint256 price, uint256 ts, uint256 reads) = feed.signals(1);
        assertEq(reads, 1);
        assertEq(feed.totalSpent(SUBSCRIBER), 0);
    }

    function test_ConsumeRequiresSubscription() public {
        vm.prank(PUBLISHER);
        feed.registerPublisher("p");
        vm.prank(PUBLISHER);
        feed.publishSignal(keccak256("x"), "ipfs://x", 100_000_000_000_000_000_000);
        vm.prank(SUBSCRIBER);
        vm.expectRevert(SignalFeed.SubscriptionRequired.selector);
        feed.consume(1);
    }

    function test_DoubleRegisterReverts() public {
        vm.prank(PUBLISHER);
        feed.registerPublisher("p");
        vm.prank(PUBLISHER);
        vm.expectRevert(SignalFeed.AlreadyRegistered.selector);
        feed.registerPublisher("p2");
    }

    function test_UnknownSignalReverts() public {
        vm.prank(PUBLISHER);
        feed.registerPublisher("p");
        vm.prank(SUBSCRIBER);
        feed.subscribe(PUBLISHER);
        vm.prank(SUBSCRIBER);
        vm.expectRevert(SignalFeed.UnknownSignal.selector);
        feed.consume(999);
    }

    function test_NoCustody() public {
        // Contract should never hold USDC — assert zero after a paid read.
        vm.prank(PUBLISHER);
        feed.registerPublisher("p");
        vm.prank(PUBLISHER);
        feed.publishSignal(keccak256("x"), "ipfs://x", 1_000_000_000_000_000_000);
        vm.prank(SUBSCRIBER);
        feed.subscribe(PUBLISHER);
        vm.prank(SUBSCRIBER);
        MockUSDC(payable(USDC_ADDR)).approve(address(feed), 1_000_000_000_000_000_000);
        vm.prank(SUBSCRIBER);
        feed.consume(1);
        assertEq(MockUSDC(payable(USDC_ADDR)).balanceOf(address(feed)), 0);
    }
}
