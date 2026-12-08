// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {MockUSDC} from "./MockUSDC.sol";

/// @notice Minimal interface the vault needs from a strategy.
interface IMockStrategy {
    function totalAssets() external view returns (uint256);
    function deposit(uint256 amount) external;
    function withdraw(uint256 amount) external;
    function accrueYield() external returns (uint256);
}

/// @title MockStrategy
/// @notice Simulated yield strategy for the demo vault. It holds USDC and
/// accrues yield at a configurable annual rate by minting test USDC to itself.
/// @dev MOCK ONLY. Real yield would come from an external protocol (Aave /
/// Morpho / tokenised T-bills). Nothing here pretends to be real backing.
/// Only the vault may deposit/withdraw; anyone may trigger yield accrual.
contract MockStrategy is Ownable, IMockStrategy {
    using SafeERC20 for IERC20;

    IERC20 public immutable asset;
    MockUSDC public immutable usdc;

    /// @notice Address of the vault allowed to move funds. Set by the owner
    /// after the vault is deployed (avoids a deploy-order circle).
    address public vault;

    /// @notice Annual yield rate in basis points (10_000 = 100%/year).
    uint256 public rateBps;

    /// @notice Timestamp of the last accrual.
    uint256 public lastAccrued;

    event YieldAccrued(uint256 amount, uint256 newTotalAssets);
    event RateUpdated(uint256 newRateBps);
    event VaultUpdated(address indexed vault);

    error NotVault();

    constructor(IERC20 asset_, MockUSDC usdc_, uint256 rateBps_) Ownable(msg.sender) {
        asset = asset_;
        usdc = usdc_;
        rateBps = rateBps_;
        lastAccrued = block.timestamp;
    }

    modifier onlyVault() {
        if (msg.sender != vault) revert NotVault();
        _;
    }

    function setVault(address vault_) external onlyOwner {
        vault = vault_;
        emit VaultUpdated(vault_);
    }

    function setRate(uint256 newRateBps) external onlyOwner {
        // Accrue at the old rate first so no yield is lost or double-counted.
        _accrueYield();
        rateBps = newRateBps;
        emit RateUpdated(newRateBps);
    }

    function totalAssets() external view override returns (uint256) {
        return asset.balanceOf(address(this));
    }

    function deposit(uint256 amount) external override onlyVault {
        asset.safeTransferFrom(msg.sender, address(this), amount);
    }

    function withdraw(uint256 amount) external override onlyVault {
        asset.safeTransfer(msg.sender, amount);
    }

    /// @notice Mint simulated yield for the time elapsed since the last accrual.
    /// Anyone may call it; it only mints what the configured rate entitles.
    function accrueYield() external override returns (uint256) {
        return _accrueYield();
    }

    function _accrueYield() internal returns (uint256 yield_) {
        uint256 elapsed = block.timestamp - lastAccrued;
        if (elapsed == 0) return 0;
        // Always move the clock forward, even at a 0% rate: otherwise the
        // zero-rate window would later be charged at whatever rate is set
        // next (the old code returned before updating lastAccrued).
        lastAccrued = block.timestamp;
        if (rateBps == 0) return 0;
        uint256 assets = asset.balanceOf(address(this));
        yield_ = (assets * rateBps * elapsed) / (365 days * 10_000);
        if (yield_ > 0) {
            usdc.mint(address(this), yield_);
            emit YieldAccrued(yield_, asset.balanceOf(address(this)));
        }
    }
}
