// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IMockStrategy} from "./MockStrategy.sol";

/// @title USDCVault — ERC-4626 yield vault (demo, Base Sepolia)
/// @notice Users deposit USDC and receive vault shares. Every asset sits in a
/// single mock strategy that accrues simulated yield; shares are redeemable for
/// USDC + yield at any time, unless the vault is paused.
/// @dev v1 starter, NOT audited. Single strategy on purpose — see README for the
/// tradeoff. Never use with real funds: the strategy mints test USDC as yield.
contract USDCVault is ERC4626, Ownable, AccessControl, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    bytes32 public constant CURATOR_ROLE = keccak256("CURATOR_ROLE");
    bytes32 public constant GUARDIAN_ROLE = keccak256("GUARDIAN_ROLE");

    /// @notice Strategy currently holding the vault's assets.
    IMockStrategy public strategy;

    /// @notice Maximum total assets the vault accepts.
    uint256 public depositCap;

    /// @notice Minimum assets per deposit (dust protection).
    uint256 public minDeposit;

    event StrategyUpdated(address indexed oldStrategy, address indexed newStrategy);
    event CapsUpdated(uint256 depositCap, uint256 minDeposit);
    event YieldHarvested(uint256 amount);

    error BelowMinDeposit();
    error ZeroStrategy();

    constructor(IERC20 asset_, IMockStrategy strategy_, uint256 depositCap_, uint256 minDeposit_)
        ERC20("USDC Yield Vault", "vUSDC")
        ERC4626(asset_)
        Ownable(msg.sender)
    {
        if (address(strategy_) == address(0)) revert ZeroStrategy();
        strategy = strategy_;
        depositCap = depositCap_;
        minDeposit = minDeposit_;
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(CURATOR_ROLE, msg.sender);
        _grantRole(GUARDIAN_ROLE, msg.sender);
        // Let the strategy pull deposits from this vault.
        IERC20(asset_).forceApprove(address(strategy_), type(uint256).max);
    }

    /// @dev Virtual-share offset: the share price starts slightly above 1:1,
    /// which makes the classic ERC-4626 inflation attack (deposit 1 wei, donate
    /// a huge amount, front-run the next depositor) cost far more than it can
    /// ever gain. See test_InflationAttackIsUnprofitable.
    function _decimalsOffset() internal pure override returns (uint8) {
        return 1;
    }

    /// @notice Assets in the vault + assets in the strategy.
    function totalAssets() public view override returns (uint256) {
        return IERC20(asset()).balanceOf(address(this)) + strategy.totalAssets();
    }

    /// @notice Accrue the strategy's simulated yield into the vault.
    /// Anyone may call it; it only accrues what the configured rate entitles.
    function harvest() external returns (uint256 yield_) {
        yield_ = strategy.accrueYield();
        emit YieldHarvested(yield_);
    }

    // ---- Limits ----

    function maxDeposit(address) public view override returns (uint256) {
        if (paused()) return 0;
        uint256 assets = totalAssets();
        if (assets >= depositCap) return 0;
        return depositCap - assets;
    }

    function maxMint(address receiver) public view override returns (uint256) {
        return convertToShares(maxDeposit(receiver));
    }

    function maxWithdraw(address owner) public view override returns (uint256) {
        if (paused()) return 0;
        return super.maxWithdraw(owner);
    }

    function maxRedeem(address owner) public view override returns (uint256) {
        if (paused()) return 0;
        return super.maxRedeem(owner);
    }

    // ---- Entry points (paused + reentrancy guarded) ----

    function deposit(uint256 assets, address receiver)
        public
        override
        whenNotPaused
        nonReentrant
        returns (uint256)
    {
        if (assets < minDeposit) revert BelowMinDeposit();
        return super.deposit(assets, receiver);
    }

    function mint(uint256 shares, address receiver)
        public
        override
        whenNotPaused
        nonReentrant
        returns (uint256)
    {
        uint256 assets = previewMint(shares);
        if (assets < minDeposit) revert BelowMinDeposit();
        return super.mint(shares, receiver);
    }

    function withdraw(uint256 assets, address receiver, address owner)
        public
        override
        whenNotPaused
        nonReentrant
        returns (uint256)
    {
        return super.withdraw(assets, receiver, owner);
    }

    function redeem(uint256 shares, address receiver, address owner)
        public
        override
        whenNotPaused
        nonReentrant
        returns (uint256)
    {
        return super.redeem(shares, receiver, owner);
    }

    // ---- Internal accounting ----

    /// @dev Standard ERC-4626 deposit, then sweep everything the vault holds
    /// into the strategy. Shares are priced on pre-deposit totals (OpenZeppelin
    /// computes them before the transfer), so the sweep cannot dilute depositors.
    function _deposit(address caller, address receiver, uint256 assets, uint256 shares)
        internal
        override
    {
        super._deposit(caller, receiver, assets, shares);
        uint256 balance = IERC20(asset()).balanceOf(address(this));
        if (balance > 0) {
            strategy.deposit(balance);
        }
    }

    /// @dev Pull what the payout needs from the strategy first, then pay out
    /// with the standard ERC-4626 withdrawal.
    function _withdraw(address caller, address receiver, address owner, uint256 assets, uint256 shares)
        internal
        override
    {
        uint256 balance = IERC20(asset()).balanceOf(address(this));
        if (balance < assets) {
            strategy.withdraw(assets - balance);
        }
        super._withdraw(caller, receiver, owner, assets, shares);
    }

    // ---- Roles ----

    /// @notice Pause deposits and withdrawals. Guardian only.
    function pause() external onlyRole(GUARDIAN_ROLE) {
        _pause();
    }

    /// @notice Unpause. Guardian only.
    function unpause() external onlyRole(GUARDIAN_ROLE) {
        _unpause();
    }

    /// @notice Change the deposit cap and minimum deposit. Curator only.
    function setCaps(uint256 newDepositCap, uint256 newMinDeposit) external onlyRole(CURATOR_ROLE) {
        depositCap = newDepositCap;
        minDeposit = newMinDeposit;
        emit CapsUpdated(newDepositCap, newMinDeposit);
    }

    /// @notice Move all assets to a new strategy. Curator only. Funds are
    /// pulled back from the old strategy first, so nothing is left behind.
    function setStrategy(IMockStrategy newStrategy) external onlyRole(CURATOR_ROLE) nonReentrant {
        if (address(newStrategy) == address(0)) revert ZeroStrategy();
        IMockStrategy oldStrategy = strategy;
        // Harvest the old strategy first: its pending (unminted) yield would
        // otherwise be lost, because totalAssets() only counts minted balance.
        oldStrategy.accrueYield();
        uint256 inOld = oldStrategy.totalAssets();
        if (inOld > 0) {
            oldStrategy.withdraw(inOld);
        }
        // Revoke the old strategy's infinite USDC allowance: without this, a
        // compromised or malicious old strategy could still pull funds from
        // this vault through transferFrom after migration.
        IERC20(asset()).forceApprove(address(oldStrategy), 0);
        strategy = newStrategy;
        IERC20(asset()).forceApprove(address(newStrategy), type(uint256).max);
        uint256 balance = IERC20(asset()).balanceOf(address(this));
        if (balance > 0) {
            newStrategy.deposit(balance);
        }
        emit StrategyUpdated(address(oldStrategy), address(newStrategy));
    }
}
