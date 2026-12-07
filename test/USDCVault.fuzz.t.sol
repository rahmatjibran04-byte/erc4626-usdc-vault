// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {USDCVault} from "../src/USDCVault.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {MockStrategy} from "../src/MockStrategy.sol";

/// @notice Fuzz tests: randomised deposit/withdraw flows must keep the vault
/// solvent and must never let a user lose principal (yield is non-negative).
contract USDCVaultFuzzTest is Test {
    MockUSDC public usdc;
    MockStrategy public strategy;
    USDCVault public vault;

    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");

    function setUp() public {
        usdc = new MockUSDC();
        strategy = new MockStrategy(usdc, usdc, 1000); // 10%/yr
        vault = new USDCVault(usdc, strategy, type(uint256).max, 1e6);
        strategy.setVault(address(vault));

        usdc.mint(alice, 10_000_000e6);
        usdc.mint(bob, 10_000_000e6);
        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
    }

    function testFuzz_DepositWithdrawRoundTrip(uint256 depositAmount, uint256 warpSeconds, uint256 redeemBps)
        public
    {
        depositAmount = bound(depositAmount, 1e6, 100_000e6);
        warpSeconds = bound(warpSeconds, 0, 365 days);
        redeemBps = bound(redeemBps, 1, 10_000);

        vm.prank(alice);
        uint256 sharesMinted = vault.deposit(depositAmount, alice);

        vm.warp(block.timestamp + warpSeconds);
        vault.harvest();

        uint256 sharesToRedeem = (sharesMinted * redeemBps) / 10_000;
        if (sharesToRedeem == 0) sharesToRedeem = 1;

        uint256 before = usdc.balanceOf(alice);
        vm.prank(alice);
        vault.redeem(sharesToRedeem, alice, alice);
        uint256 redeemed = usdc.balanceOf(alice) - before;

        // Yield is non-negative, so the redeemed value per share is never
        // below the deposited value per share (allowing one unit of rounding
        // per share minted).
        assertGe(redeemed * sharesMinted + sharesMinted, depositAmount * sharesToRedeem);
        // Shares stay fully backed after the round trip.
        assertLe(vault.convertToAssets(vault.totalSupply()), vault.totalAssets());
    }

    function testFuzz_TwoUsersFullRedemption(uint256 amount1, uint256 amount2, uint256 warpSeconds) public {
        amount1 = bound(amount1, 1e6, 100_000e6);
        amount2 = bound(amount2, 1e6, 100_000e6);
        warpSeconds = bound(warpSeconds, 0, 365 days);

        vm.prank(alice);
        vault.deposit(amount1, alice);
        vm.prank(bob);
        vault.deposit(amount2, bob);

        vm.warp(block.timestamp + warpSeconds);
        vault.harvest();

        uint256 aliceBefore = usdc.balanceOf(alice);
        uint256 bobBefore = usdc.balanceOf(bob);

        // Cache share balances first: a view call would consume the prank.
        uint256 aliceShares = vault.balanceOf(alice);
        uint256 bobShares = vault.balanceOf(bob);

        vm.prank(alice);
        vault.redeem(aliceShares, alice, alice);
        vm.prank(bob);
        vault.redeem(bobShares, bob, bob);

        // Nobody loses principal (yield is non-negative; allow dust).
        assertGe(usdc.balanceOf(alice) - aliceBefore + 100, amount1);
        assertGe(usdc.balanceOf(bob) - bobBefore + 100, amount2);
        // After everyone exits, only rounding dust may remain.
        assertEq(vault.totalSupply(), 0);
        assertLe(vault.totalAssets(), 1000);
    }
}
