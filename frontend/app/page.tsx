"use client";

import { useEffect, useState } from "react";
import { formatUnits, maxUint256, parseUnits } from "viem";
import {
  useAccount,
  useConnect,
  useDisconnect,
  useReadContract,
  useWaitForTransactionReceipt,
  useWriteContract,
} from "wagmi";
import { baseSepolia } from "wagmi/chains";
import { VAULT_ADDRESS, isVaultDeployed } from "@/lib/config";
import { vaultAbi } from "@/lib/vaultAbi";
import { usdcAbi } from "@/lib/usdcAbi";

const SHARE_DECIMALS = 7;
const USDC_DECIMALS = 6;

function fmtUSDC(v?: bigint) {
  if (v === undefined) return "—";
  return (
    Number(formatUnits(v, USDC_DECIMALS)).toLocaleString("id-ID", {
      maximumFractionDigits: 2,
    }) + " USDC"
  );
}

function fmtShares(v?: bigint) {
  if (v === undefined) return "—";
  return (
    Number(formatUnits(v, SHARE_DECIMALS)).toLocaleString("id-ID", {
      maximumFractionDigits: 2,
    }) + " share"
  );
}

function shortAddress(a?: string) {
  if (!a) return "";
  return a.slice(0, 6) + "…" + a.slice(-4);
}

export default function Home() {
  const { address, isConnected, chainId } = useAccount();
  const { connect, connectors, isPending: isConnecting } = useConnect();
  const { disconnect } = useDisconnect();
  const { writeContract, data: txHash, isPending: isWriting, error: writeError } = useWriteContract();
  const { isSuccess: txConfirmed } = useWaitForTransactionReceipt({ hash: txHash });

  const [depositAmount, setDepositAmount] = useState("");
  const [withdrawAmount, setWithdrawAmount] = useState("");
  const [redeemAmount, setRedeemAmount] = useState("");
  const [notice, setNotice] = useState("");

  const vault = VAULT_ADDRESS as `0x${string}`;
  const enabled = isVaultDeployed;

  // --- Data vault ---
  const vaultName = useReadContract({ address: vault, abi: vaultAbi, functionName: "name", query: { enabled } });
  const vaultSymbol = useReadContract({ address: vault, abi: vaultAbi, functionName: "symbol", query: { enabled } });
  const totalAssets = useReadContract({ address: vault, abi: vaultAbi, functionName: "totalAssets", query: { enabled } });
  const totalSupply = useReadContract({ address: vault, abi: vaultAbi, functionName: "totalSupply", query: { enabled } });
  const paused = useReadContract({ address: vault, abi: vaultAbi, functionName: "paused", query: { enabled } });
  const depositCap = useReadContract({ address: vault, abi: vaultAbi, functionName: "depositCap", query: { enabled } });
  const minDeposit = useReadContract({ address: vault, abi: vaultAbi, functionName: "minDeposit", query: { enabled } });
  const assetAddress = useReadContract({ address: vault, abi: vaultAbi, functionName: "asset", query: { enabled } });
  const sharePrice = useReadContract({
    address: vault,
    abi: vaultAbi,
    functionName: "convertToAssets",
    args: [10_000_000n], // 1 share penuh (share punya 7 desimal)
    query: { enabled },
  });

  // --- Data pengguna ---
  const myShares = useReadContract({
    address: vault, abi: vaultAbi, functionName: "balanceOf", args: [address ?? "0x0000000000000000000000000000000000000000"],
    query: { enabled: enabled && !!address },
  });
  const usdcAddress = assetAddress.data as `0x${string}` | undefined;
  const myUsdc = useReadContract({
    address: usdcAddress, abi: usdcAbi, functionName: "balanceOf", args: [address ?? "0x0000000000000000000000000000000000000000"],
    query: { enabled: enabled && !!address && !!usdcAddress },
  });
  const myAllowance = useReadContract({
    address: usdcAddress, abi: usdcAbi, functionName: "allowance",
    args: [address ?? "0x0000000000000000000000000000000000000000", vault],
    query: { enabled: enabled && !!address && !!usdcAddress },
  });

  // --- Preview ---
  const depositValue = depositAmount ? parseUnits(depositAmount, USDC_DECIMALS) : 0n;
  const previewDeposit = useReadContract({
    address: vault, abi: vaultAbi, functionName: "previewDeposit", args: [depositValue],
    query: { enabled: enabled && depositValue > 0n },
  });
  const withdrawValue = withdrawAmount ? parseUnits(withdrawAmount, USDC_DECIMALS) : 0n;
  const previewWithdraw = useReadContract({
    address: vault, abi: vaultAbi, functionName: "previewWithdraw", args: [withdrawValue],
    query: { enabled: enabled && withdrawValue > 0n },
  });
  const redeemValue = redeemAmount ? parseUnits(redeemAmount, SHARE_DECIMALS) : 0n;
  const previewRedeem = useReadContract({
    address: vault, abi: vaultAbi, functionName: "previewRedeem", args: [redeemValue],
    query: { enabled: enabled && redeemValue > 0n },
  });

  const refetchAll = () => {
    [totalAssets, totalSupply, sharePrice, myShares, myUsdc, myAllowance].forEach((r) => r.refetch());
  };

  useEffect(() => {
    if (txConfirmed) {
      setNotice("Berhasil! Saldo sudah diperbarui.");
      refetchAll();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [txConfirmed]);

  useEffect(() => {
    if (writeError) setNotice("Gagal: " + (writeError.message.split("\n")[0] ?? "transaksi ditolak"));
  }, [writeError]);

  const onWrongChain = isConnected && chainId !== baseSepolia.id;
  const formsDisabled = !enabled || !isConnected || onWrongChain || paused.data === true;
  const allowanceOk = (myAllowance.data ?? 0n) >= depositValue && depositValue > 0n;

  function doApprove() {
    if (!usdcAddress) return;
    setNotice("Mengirim persetujuan USDC, tunggu sebentar…");
    writeContract({ address: usdcAddress, abi: usdcAbi, functionName: "approve", args: [vault, maxUint256] });
  }

  function doDeposit() {
    if (!address || depositValue <= 0n) return;
    setNotice("Mengirim deposit, tunggu sebentar…");
    writeContract({ address: vault, abi: vaultAbi, functionName: "deposit", args: [depositValue, address] });
  }

  function doWithdraw() {
    if (!address || withdrawValue <= 0n) return;
    setNotice("Mengirim penarikan, tunggu sebentar…");
    writeContract({ address: vault, abi: vaultAbi, functionName: "withdraw", args: [withdrawValue, address, address] });
  }

  function doRedeem() {
    if (!address || redeemValue <= 0n) return;
    setNotice("Mengirim penukaran share, tunggu sebentar…");
    writeContract({ address: vault, abi: vaultAbi, functionName: "redeem", args: [redeemValue, address, address] });
  }

  return (
    <main className="container">
      <header className="header">
        <div>
          <h1>USDC Vault</h1>
          <p className="subtitle">Simpan USDC, dapat share, tarik kapan saja — Base Sepolia (testnet)</p>
        </div>
        {isConnected ? (
          <div className="wallet">
            <span>{shortAddress(address)}</span>
            <button className="btn btn-secondary" onClick={() => disconnect()}>Putuskan</button>
          </div>
        ) : (
          <button
            className="btn btn-primary"
            disabled={isConnecting}
            onClick={() => {
              const injected = connectors.find((c) => c.id === "injected") ?? connectors[0];
              if (injected) connect({ connector: injected });
            }}
          >
            {isConnecting ? "Menghubungkan…" : "Hubungkan Wallet"}
          </button>
        )}
      </header>

      {!enabled && (
        <div className="banner">
          Kontrak belum di-deploy. Halaman ini hanya tampilan — form deposit, tarik, dan
          tukar share tidak aktif sampai alamat kontrak diisi di{" "}
          <code>NEXT_PUBLIC_VAULT_ADDRESS</code>.
        </div>
      )}

      {enabled && onWrongChain && (
        <div className="banner">
          Wallet kamu terhubung ke jaringan lain. Pindah ke <b>Base Sepolia</b> di
          wallet kamu untuk memakai vault ini.
        </div>
      )}

      {enabled && paused.data === true && (
        <div className="banner">Vault sedang dijeda (pause). Deposit dan penarikan tidak aktif untuk sementara.</div>
      )}

      <section className="card">
        <h2>Info Vault</h2>
        <div className="stats">
          <div><span>Nama</span><b>{enabled ? `${vaultName.data ?? "—"} (${vaultSymbol.data ?? "—"})` : "—"}</b></div>
          <div><span>Total aset di vault</span><b>{fmtUSDC(totalAssets.data)}</b></div>
          <div><span>Total share beredar</span><b>{fmtShares(totalSupply.data)}</b></div>
          <div><span>Harga 1 share</span><b>{fmtUSDC(sharePrice.data)}</b></div>
          <div><span>Batas deposit</span><b>{fmtUSDC(depositCap.data)}</b></div>
          <div><span>Deposit minimum</span><b>{fmtUSDC(minDeposit.data)}</b></div>
          <div><span>Alamat kontrak</span><b>{enabled ? shortAddress(VAULT_ADDRESS) : "belum di-deploy"}</b></div>
        </div>
      </section>

      <section className="card">
        <h2>Saldo Kamu</h2>
        <div className="stats">
          <div><span>Saldo USDC</span><b>{isConnected ? fmtUSDC(myUsdc.data) : "hubungkan wallet dulu"}</b></div>
          <div><span>Saldo share</span><b>{isConnected ? fmtShares(myShares.data) : "hubungkan wallet dulu"}</b></div>
          <div><span>Share kamu ≈</span><b>{isConnected && myShares.data ? fmtUSDC(sharePrice.data !== undefined && myShares.data !== undefined ? (sharePrice.data * myShares.data) / 10_000_000n : undefined) : "—"}</b></div>
        </div>
      </section>

      <section className="card">
        <h2>Deposit — USDC jadi share</h2>
        <label>
          Jumlah USDC
          <input
            type="number" min="0" step="0.01" placeholder="mis. 100"
            value={depositAmount}
            onChange={(e) => setDepositAmount(e.target.value)}
            disabled={formsDisabled}
          />
        </label>
        <p className="hint">Kamu dapat sekitar {fmtShares(previewDeposit.data)}.</p>
        {depositValue > 0n && !allowanceOk && (
          <button className="btn btn-secondary" onClick={doApprove} disabled={formsDisabled || isWriting}>
            1. Setujui USDC dulu
          </button>
        )}
        <button className="btn btn-primary" onClick={doDeposit} disabled={formsDisabled || isWriting || depositValue <= 0n || !allowanceOk}>
          {isWriting ? "Mengirim…" : "2. Deposit"}
        </button>
      </section>

      <section className="card">
        <h2>Tarik — USDC keluar</h2>
        <label>
          Jumlah USDC yang mau ditarik
          <input
            type="number" min="0" step="0.01" placeholder="mis. 50"
            value={withdrawAmount}
            onChange={(e) => setWithdrawAmount(e.target.value)}
            disabled={formsDisabled}
          />
        </label>
        <p className="hint">Perlu sekitar {fmtShares(previewWithdraw.data)}.</p>
        <button className="btn btn-primary" onClick={doWithdraw} disabled={formsDisabled || isWriting || withdrawValue <= 0n}>
          {isWriting ? "Mengirim…" : "Tarik USDC"}
        </button>
      </section>

      <section className="card">
        <h2>Tukar share jadi USDC</h2>
        <label>
          Jumlah share yang mau ditukar
          <input
            type="number" min="0" step="0.01" placeholder="mis. 100"
            value={redeemAmount}
            onChange={(e) => setRedeemAmount(e.target.value)}
            disabled={formsDisabled}
          />
        </label>
        <p className="hint">Kamu dapat sekitar {fmtUSDC(previewRedeem.data)}.</p>
        <button className="btn btn-primary" onClick={doRedeem} disabled={formsDisabled || isWriting || redeemValue <= 0n}>
          {isWriting ? "Mengirim…" : "Tukar Share"}
        </button>
      </section>

      {notice && <p className="notice">{notice}</p>}
      {txHash && <p className="hint">ID transaksi: {txHash}</p>}

      <footer className="footer">
        Ini aplikasi testnet — jangan kirim USDC asli. Kontrak: USDCVault (ERC-4626) di Base Sepolia.
      </footer>
    </main>
  );
}
