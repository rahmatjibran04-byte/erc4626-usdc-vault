// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {USDCVault} from "../src/USDCVault.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {MockStrategy} from "../src/MockStrategy.sol";

/// @notice Handler: the fuzzer calls these actions in random order.
/// Actors are funded once in setUp; deposits come from their own balances.
contract VaultHandler is Test {
    USDCVault public vault;
    MockUSDC public usdc;
    MockStrategy public strategy;

    address[] public actors;

    constructor(USDCVault vault_, MockUSDC usdc_, MockStrategy strategy_, address[3] memory actors_) {
        vault = vault_;
        usdc = usdc_;
        strategy = strategy_;
        actors.push(actors_[0]);
        actors.push(actors_[1]);
        actors.push(actors_[2]);
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function deposit(uint256 amountSeed, uint256 actorSeed) external {
        address actor = _actor(actorSeed);
        uint256 balance = usdc.balanceOf(actor);
        if (balance == 0) return;
        uint256 amount = bound(amountSeed, 1e6, balance);
        vm.prank(actor);
        vault.deposit(amount, actor);
    }

    function withdraw(uint256 sharesSeed, uint256 actorSeed) external {
        address actor = _actor(actorSeed);
        uint256 shares = vault.balanceOf(actor);
        if (shares == 0) return;
        uint256 toRedeem = bound(sharesSeed, 1, shares);
        vm.prank(actor);
        vault.redeem(toRedeem, actor, actor);
    }

    function accrue(uint256 secondsSeed) external {
        uint256 jump = bound(secondsSeed, 0, 30 days);
        vm.warp(block.timestamp + jump);
        vault.harvest();
    }

    function donate(uint256 amountSeed) external {
        // An outsider donates USDC straight to the strategy (the inflation
        // attack shape). Accounting must stay consistent.
        uint256 amount = bound(amountSeed, 0, 100_000e6);
        if (usdc.balanceOf(address(this)) < amount) return;
        usdc.transfer(address(strategy), amount);
    }
}

/// @notice Invariant tests: these properties must hold after EVERY random
/// sequence of deposits, withdrawals, yield accruals and donations.
contract USDCVaultInvariantTest is StdInvariant, Test {
    MockUSDC public usdc;
    MockStrategy public strategy;
    USDCVault public vault;
    VaultHandler public handler;

    uint256 public lastPrice; // assets per 1e6 shares (1 USDC of shares)

    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");
    address public carol = makeAddr("carol");

    function setUp() public {
        usdc = new MockUSDC();
        strategy = new MockStrategy(usdc, usdc, 1000); // 10%/yr
        vault = new USDCVault(usdc, strategy, type(uint256).max, 1e6);
        strategy.setVault(address(vault));

        address[3] memory actors = [alice, bob, carol];
        handler = new VaultHandler(vault, usdc, strategy, actors);

        for (uint256 i = 0; i < actors.length; i++) {
            usdc.mint(actors[i], 1_000_000e6);
            vm.prank(actors[i]);
            usdc.approve(address(vault), type(uint256).max);
        }
        // Handler funds its own donations.
        usdc.mint(address(handler), 10_000_000e6);

        lastPrice = 1e6; // shares start 1:1 with USDC
        targetContract(address(handler));
    }

    /// @notice Vault accounting: total assets always equal what the vault
    /// holds plus what the strategy holds. No funds appear or disappear.
    function invariant_AccountingIdentity() public view {
        assertEq(
            vault.totalAssets(),
            usdc.balanceOf(address(vault)) + strategy.totalAssets(),
            "totalAssets != vault balance + strategy balance"
        );
    }

    /// @notice Every share in existence is fully backed by vault assets.
    function invariant_SharesFullyBacked() public view {
        assertLe(
            vault.convertToAssets(vault.totalSupply()),
            vault.totalAssets(),
            "shares are worth more than the vault holds"
        );
    }

    /// @notice The share price never falls: yield and donations only push it
    /// up, deposits and withdrawals are pro-rata. Probe with 10e6 share-units
    /// (= 1.0 share at 7 decimals), which is worth 1e6 asset-units at start.
    function invariant_SharePriceNeverFalls() public {
        uint256 price = vault.convertToAssets(10e6);
        assertGe(price, lastPrice, "share price fell");
        lastPrice = price;
    }
}
