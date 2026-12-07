# USDC Vault — Frontend

Aplikasi web (Next.js + TypeScript) untuk vault ERC-4626 `USDCVault` di
Base Sepolia (testnet). Pengguna menghubungkan wallet (MetaMask), lalu bisa
deposit USDC → dapat share, tarik USDC, atau tukar share jadi USDC.

## Cara menjalankan

```bash
npm install
npm run dev      # jalan di http://localhost:3000
npm run build    # build produksi
npm start        # jalankan hasil build
```

## Env yang dibutuhkan

Salin `.env.example` menjadi `.env.local`, lalu isi:

- `NEXT_PUBLIC_VAULT_ADDRESS` — alamat kontrak USDCVault hasil deploy ke
  Base Sepolia. **Wajib** untuk mengaktifkan form. Kalau kosong, halaman
  menampilkan "kontrak belum di-deploy" dan semua form nonaktif.
- `NEXT_PUBLIC_BASE_SEPOLIA_RPC_URL` — (opsional) RPC Base Sepolia sendiri.
  Kosong = pakai RPC publik bawaan.

## Yang dipakai

- Next.js 16 (App Router) + TypeScript
- wagmi + viem untuk koneksi wallet dan panggilan kontrak
- Koneksi wallet: injected connector (MetaMask). Tanpa WalletConnect atau
  layanan berbayar.

## Catatan

- Ini aplikasi **testnet** — jangan kirim USDC asli.
- ABI kontrak ada di `lib/vaultAbi.ts` (digenerate dari
  `out/USDCVault.sol/USDCVault.json` hasil `forge build`). Regenerate kalau
  kontrak berubah.
- Alamat kontrak HARUS dari env, bukan hardcode di kode.
- Deploy kontrak belum dilakukan — script deploy ada di `../script/Deploy.s.sol`.
