// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "forge-std/console.sol";
import "../src/SignalFeed.sol";

/// @notice Deploy: forge script script/Deploy.s.sol:Deploy --rpc-url bsc --broadcast --verify
/// @dev TREASURY must be set via env var TREASURY_ADDRESS. Disclose this address in submission.
contract Deploy is Script {
    function run() external {
        address treasury = vm.envAddress("TREASURY_ADDRESS");
        require(treasury != address(0), "TREASURY_ADDRESS not set");

        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);
        SignalFeed feed = new SignalFeed(treasury);
        vm.stopBroadcast();

        console.log("SignalFeed deployed at:", address(feed));
        console.log("Treasury (5% fee):", treasury);
        console.log("Agent ID gate:", feed.AGENT_ID());
        console.log("USDC:", feed.USDC());
    }
}
