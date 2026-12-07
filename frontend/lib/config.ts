// Konfigurasi wagmi: jaringan Base Sepolia (chain id 84532), koneksi wallet
// lewat injected connector (mis. MetaMask). Tanpa WalletConnect / layanan berbayar.
import { createConfig, http } from "wagmi";
import { baseSepolia } from "wagmi/chains";
import { injected } from "wagmi/connectors";

// Alamat kontrak USDCVault — WAJIB dari env, bukan hardcode.
// Kosong kalau kontrak belum di-deploy.
export const VAULT_ADDRESS = (process.env.NEXT_PUBLIC_VAULT_ADDRESS ||
  "") as `0x${string}` | "";

export const isVaultDeployed = VAULT_ADDRESS !== "";

const rpcUrl = process.env.NEXT_PUBLIC_BASE_SEPOLIA_RPC_URL || undefined;

export const config = createConfig({
  chains: [baseSepolia],
  connectors: [injected()],
  transports: {
    [baseSepolia.id]: http(rpcUrl),
  },
  ssr: true,
});
