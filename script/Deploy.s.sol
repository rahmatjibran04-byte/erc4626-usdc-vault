// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {USDCVault} from "../src/USDCVault.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {MockStrategy} from "../src/MockStrategy.sol";

/// @notice Deploys the demo vault stack (MockUSDC + MockStrategy + USDCVault).
/// @dev TESTNET DEMO ONLY — MockUSDC is a test token, NOT real USDC.
/// Requires PRIVATE_KEY and RPC_URL env vars. No real deployment happens here;
/// run it yourself when you have a funded Sepolia deployer key:
///   forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast
contract Deploy is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(deployerKey);

        MockUSDC usdc = new MockUSDC();
        // 1000 bps = 10% simulated yield per year.
        MockStrategy strategy = new MockStrategy(usdc, usdc, 1000);
        // Deposit cap 1_000_000 USDC, minimum deposit 1 USDC.
        USDCVault vault = new USDCVault(usdc, strategy, 1_000_000e6, 1e6);
        strategy.setVault(address(vault));

        vm.stopBroadcast();

        console.log("MockUSDC:     ", address(usdc));
        console.log("MockStrategy: ", address(strategy));
        console.log("USDCVault:    ", address(vault));
    }
}
