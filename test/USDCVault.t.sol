// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {USDCVault} from "../src/USDCVault.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {MockStrategy} from "../src/MockStrategy.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

/// @notice Unit tests for USDCVault. Covers deposits, withdrawals, yield,
/// caps, pause, roles, preview math, strategy migration and the inflation attack.
contract USDCVaultTest is Test {
    MockUSDC public usdc;
    MockStrategy public strategy;
    USDCVault public vault;

    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");
    address public attacker = makeAddr("attacker");
    address public victim = makeAddr("victim");

    uint256 public constant RATE_BPS = 1000; // 10%/year
    uint256 public constant DEPOSIT_CAP = 1_000_000e6;
    uint256 public constant MIN_DEPOSIT = 1e6; // 1 USDC

    function setUp() public {
        usdc = new MockUSDC();
        strategy = new MockStrategy(usdc, usdc, RATE_BPS);
        vault = new USDCVault(usdc, strategy, DEPOSIT_CAP, MIN_DEPOSIT);
        strategy.setVault(address(vault));

        usdc.mint(alice, 1_000_000e6);
        usdc.mint(bob, 1_000_000e6);
        usdc.mint(attacker, 20_000_000e6);
        usdc.mint(victim, 1_000_000e6);

        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(attacker);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(victim);
        usdc.approve(address(vault), type(uint256).max);
    }

    function test_DepositMintsShares() public {
        vm.prank(alice);
        uint256 shares = vault.deposit(1000e6, alice);

        // Shares have 7 decimals (asset 6 + offset 1), so 1_000 USDC mints
        // 10_000 share-units = 1_000.0 shares.
        assertEq(shares, 10000e6, "first deposit mints 10x share-units (7 decimals)");
        assertEq(vault.balanceOf(alice), 10000e6);
        assertEq(vault.totalAssets(), 1000e6);
        assertEq(usdc.balanceOf(address(strategy)), 1000e6, "assets swept to strategy");
        assertEq(usdc.balanceOf(address(vault)), 0, "vault holds nothing after sweep");
    }

    function test_WithdrawReturnsPrincipalPlusYield() public {
        vm.prank(alice);
        vault.deposit(10_000e6, alice);

        vm.warp(block.timestamp + 365 days);
        vault.harvest();

        uint256 before = usdc.balanceOf(alice);
        vm.prank(alice);
        uint256 sharesBurned = vault.withdraw(10_000e6, alice, alice);

        // withdraw() returns the shares burned, not the assets.
        assertEq(usdc.balanceOf(alice) - before, 10_000e6, "receives the 10_000 USDC asked for");
        assertGe(sharesBurned, 90_000e6);
        assertLe(sharesBurned, 91_000e6);
        // The ~1_000 USDC of yield stays in her remaining shares.
        assertGe(vault.convertToAssets(vault.balanceOf(alice)), 999e6);
        assertLe(vault.convertToAssets(vault.balanceOf(alice)), 1001e6);
    }

    function test_RedeemWorks() public {
        vm.prank(alice);
        uint256 shares = vault.deposit(5000e6, alice);

        vm.warp(block.timestamp + 30 days);
        vault.harvest();

        uint256 before = usdc.balanceOf(alice);
        vm.prank(alice);
        vault.redeem(shares, alice, alice);

        assertGt(usdc.balanceOf(alice) - before, 5000e6, "redeem returns principal + yield");
    }

    function test_HarvestAccruesYield() public {
        vm.prank(alice);
        vault.deposit(10_000e6, alice);

        vm.warp(block.timestamp + 30 days);
        vault.harvest();

        // 10_000 * 10% * 30/365 = ~82.19 USDC of yield.
        assertGe(vault.totalAssets(), 10_082_000_000);
        assertLe(vault.totalAssets(), 10_083_000_000);
    }

    function test_DepositCapEnforced() public {
        vault.setCaps(500e6, MIN_DEPOSIT);

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(ERC4626.ERC4626ExceededMaxDeposit.selector, alice, 1000e6, 500e6)
        );
        vault.deposit(1000e6, alice);
    }

    function test_MinDepositEnforced() public {
        vm.prank(alice);
        vm.expectRevert(USDCVault.BelowMinDeposit.selector);
        vault.deposit(MIN_DEPOSIT - 1, alice);
    }

    function test_PauseBlocksDepositAndWithdraw() public {
        vm.prank(alice);
        vault.deposit(1000e6, alice);

        vault.pause();

        vm.prank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vault.deposit(1000e6, alice);

        vm.prank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vault.withdraw(100e6, alice, alice);

        vault.unpause();

        vm.prank(alice);
        vault.deposit(1000e6, alice);
    }

    function test_OnlyGuardianCanPause() public {
        bytes32 guardianRole = vault.GUARDIAN_ROLE();
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                alice,
                guardianRole
            )
        );
        vault.pause();
    }

    function test_OnlyCuratorCanSetCaps() public {
        bytes32 curatorRole = vault.CURATOR_ROLE();
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector,
                alice,
                curatorRole
            )
        );
        vault.setCaps(1, 1);
    }

    function test_PreviewMath() public {
        // Shares carry 7 decimals (asset 6 + offset 1): 1_000 USDC previews 10_000 share-units.
        assertEq(vault.previewDeposit(1000e6), 10000e6, "empty vault previews 10x share-units");
        assertEq(vault.convertToShares(1000e6), 10000e6);

        vm.prank(alice);
        vault.deposit(10_000e6, alice);
        vm.warp(block.timestamp + 365 days);
        vault.harvest();

        // After a year of 10% yield, 1_000 shares (10_000e6 share-units) are
        // worth ~1_100 USDC — more than the 1_000 USDC they cost.
        assertGt(vault.convertToAssets(10_000e6), 1_000e6);
        // Round-trip is (nearly) lossless.
        assertGe(vault.convertToAssets(vault.convertToShares(1000e6)), 999e6);
    }

    function test_StrategyMigration() public {
        vm.prank(alice);
        vault.deposit(5000e6, alice);

        MockStrategy strategy2 = new MockStrategy(usdc, usdc, RATE_BPS);
        strategy2.setVault(address(vault));

        vault.setStrategy(strategy2);

        assertEq(address(vault.strategy()), address(strategy2));
        assertEq(usdc.balanceOf(address(strategy)), 0, "old strategy emptied");
        assertEq(usdc.balanceOf(address(strategy2)), 5000e6, "new strategy holds funds");
        assertEq(vault.totalAssets(), 5000e6, "total assets unchanged by migration");
    }

    function test_InflationAttackIsUnprofitable() public {
        // Fresh vault with no minimum, so the classic 1-wei first deposit works.
        MockStrategy s2 = new MockStrategy(usdc, usdc, RATE_BPS);
        USDCVault v2 = new USDCVault(usdc, s2, type(uint256).max, 0);
        s2.setVault(address(v2));

        // Attacker deposits 1 wei, then donates 10_000 USDC to the strategy,
        // hoping the next depositor's shares round to ~0 so the attacker can
        // redeem the whole pool with their 1 share.
        vm.prank(attacker);
        usdc.approve(address(v2), type(uint256).max);
        vm.prank(victim);
        usdc.approve(address(v2), type(uint256).max);
        vm.prank(attacker);
        uint256 attackerShares = v2.deposit(1, attacker);
        // The decimals offset mints 10 share-units for the 1-wei deposit.
        assertEq(attackerShares, 10);
        vm.prank(attacker);
        usdc.transfer(address(s2), 10_000e6);

        // Victim deposits 10_000 USDC and still receives shares.
        vm.prank(victim);
        uint256 victimShares = v2.deposit(10_000e6, victim);
        assertGt(victimShares, 0, "victim still receives shares thanks to the offset");

        // Attacker cashes out everything they own.
        vm.prank(attacker);
        uint256 attackerOut = v2.redeem(attackerShares, attacker, attacker);

        // Attacker put in 1 wei + 10_000 USDC and gets back ~5_128 USDC:
        // the offset makes the attack lose about half the donation.
        assertLt(attackerOut, 6_000e6, "attack loses ~half the donation");
        assertLt(attackerOut, 10_000e6 + 1, "attack is strictly unprofitable");

        // The victim keeps at least 90% of their deposit (the small loss is
        // rounding at tiny share counts; negligible at realistic sizes).
        vm.prank(victim);
        uint256 victimOut = v2.redeem(victimShares, victim, victim);
        assertGe(victimOut, 9_000e6, "victim keeps >= 90% of their deposit");
    }

    function test_StrategyRejectsNonVault() public {
        vm.prank(alice);
        vm.expectRevert(MockStrategy.NotVault.selector);
        strategy.deposit(1e6);
    }

    function test_HarvestIsPermissionless() public {
        vm.prank(alice);
        vault.deposit(10_000e6, alice);
        vm.warp(block.timestamp + 30 days);
        vm.prank(bob);
        uint256 harvested = vault.harvest();
        assertGt(harvested, 0);
    }

    function test_ZeroRatePeriodDoesNotAccrueLater() public {
        // Regression test (security review, 8 Des 2026): the old _accrueYield
        // returned early at a 0% rate WITHOUT moving lastAccrued, so a later
        // rate increase charged the new rate for the whole zero-rate window.
        vm.prank(alice);
        vault.deposit(10_000e6, alice);

        strategy.setRate(0); // 0% for a year
        vm.warp(block.timestamp + 365 days);
        strategy.setRate(RATE_BPS); // back to 10%
        vm.warp(block.timestamp + 365 days);
        vault.harvest();

        // Yield must be ~10% of ONE year (~1_000 USDC), not two (~2_000).
        assertGe(vault.totalAssets(), 10_000e6 + 900e6);
        assertLe(vault.totalAssets(), 10_000e6 + 1_100e6);
    }

    function test_StrategyMigrationKeepsPendingYield() public {
        // Regression test (security review, 8 Des 2026): the old setStrategy
        // read totalAssets() without harvesting first, so yield accrued but
        // not yet minted was lost on migration.
        vm.prank(alice);
        vault.deposit(10_000e6, alice);
        vm.warp(block.timestamp + 30 days);
        // ~82.19 USDC of yield is pending but not yet harvested.

        MockStrategy strategy2 = new MockStrategy(usdc, usdc, RATE_BPS);
        strategy2.setVault(address(vault));
        vault.setStrategy(strategy2);

        // Migration harvests the old strategy first, so pending yield survives.
        assertGe(vault.totalAssets(), 10_082_000_000);
        assertLe(vault.totalAssets(), 10_083_000_000);
    }

    function test_OldStrategyAllowanceRevokedAfterMigration() public {
        // Regression test (security review, 8 Des 2026): the old setStrategy
        // left the old strategy's infinite USDC allowance in place, so a
        // compromised old strategy could still pull funds after migration.
        MockStrategy strategy2 = new MockStrategy(usdc, usdc, RATE_BPS);
        strategy2.setVault(address(vault));
        vault.setStrategy(strategy2);

        assertEq(usdc.allowance(address(vault), address(strategy)), 0, "old strategy allowance revoked");
        assertEq(usdc.allowance(address(vault), address(strategy2)), type(uint256).max);
    }
}
