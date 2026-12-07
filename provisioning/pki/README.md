# pve-minipc PKI 备份与信任脚本

## 证书链

```text
root-ca (共用, 100 年, CN=pve-minipc Root CA)
└── ca-<env> (每环境 10 年, CN=ca-<env>, cert-manager 自动续签)
    └── leaf-<env>.internal (1 年, cert-manager 自动续签)
```

- 根 CA 和中间 CA 由 openssl 生成，私钥和证书都保留在本目录。中间 CA 在集群内由 cert-manager 以 Certificate（isCA）管理并自动续签。
- 叶子证书离线副本也保留在本目录；集群内实际生效的叶子证书由 cert-manager 签发。
- **实验环境专用**：本目录包含明文私钥，提交进 git 等于私钥泄露。生产环境禁止这么做。

## 文件

- `root-ca.key` / `root-ca.crt`：共用根 CA。
- `10-trust-root-ca-linux.sh`：Linux 安装根 CA 到系统信任库。
- `11-trust-root-ca-macos.sh`：macOS 安装根 CA 到 System keychain。
- `12-trust-root-ca-windows.ps1`：Windows 安装根 CA 到 LocalMachine\Root（需管理员，非管理员会自动提权）。
- `12-trust-root-ca-windows.bat`：Windows 双击入口，自动提权并调用上面的 ps1，结束后停住窗口。
- `01-export-certs.sh`：从各集群导出当前实际生效的证书覆盖本目录副本。
- `02-check-expiry.sh`：检查本目录所有证书到期时间；有过期或 90 天内到期时退出码为 1（阈值可用 `WARN_DAYS` 覆盖）。

## 使用

信任根 CA（只需一次）：

```bash
bash provisioning/pki/trust-root-ca-linux.sh
bash provisioning/pki/trust-root-ca-macos.sh
# Windows: 直接双击 12-trust-root-ca-windows.bat（推荐）
#          或管理员运行 powershell -File provisioning\pki\12-trust-root-ca-windows.ps1
```

导出实际生效证书：

```bash
bash provisioning/pki/01-export-certs.sh
```

检查证书过期时间：

```bash
bash provisioning/pki/02-check-expiry.sh
# WARN_DAYS=180 bash provisioning/pki/check-expiry.sh
```

## Windows 远程桌面（RDP）使用本 CA 签发证书

默认每台 Windows 用自签证书，客户端每次都告警。改成由本 CA 签发后，只要客户端信任 `root-ca.crt`，远程桌面就不再告警——和 `*.shared.internal` 是同一套信任根。

**1. 在 Mac/Linux 上生成 RDP 证书**（`<SAN>` 必须包含你在远程桌面客户端里实际输入的主机名或 IP，否则仍会告警）：

```bash
bash provisioning/pki/gen-rdp-cert.sh vm-win01 shared \
    DNS:vm-win01.shared.internal DNS:vm-win01 IP:192.168.5.101
# 输出 provisioning/pki/rdp/vm-win01.{key,crt,pfx}，PFX 密码默认 pve-minipc
# 可用 RDP_PFX_PASSWORD=xxx 覆盖
```

**2. 把 `root-ca.crt`、`ca-shared.crt`、`rdp/vm-win01.pfx` 复制到目标 Windows**，以管理员运行：

```powershell
powershell -File install-rdp-cert.ps1 -PfxPath .\vm-win01.pfx -EnvName shared
# 想在方便时立刻生效（会断开会中会话）：加 -RestartService
```

脚本会：根 CA → `LocalMachine\Root`，中间 CA → `LocalMachine\CA`，叶子+私钥 → `LocalMachine\My`；给 NETWORK SERVICE 授予私钥读取权限；写注册表 `HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp` 的 `SSLCertificateSHA1Hash`（REG_BINARY）。该值就是 RDP 用哪张证书的开关，不改的话 RDP 继续用自签证书。

**3. 客户端**：Mac 上 `root-ca.crt` 已在 System keychain（此前已装）；Windows 客户端用 `trust-root-ca-windows.ps1` 装根 CA。连接时务必用 SAN 里的名字/IP。

排错：连上后仍告警，先在目标机用 `certutil -store My` 看指纹是否与注册表 `SSLCertificateSHA1Hash` 一致，再确认私钥 ACL 含 NETWORK SERVICE。

## 注意

- 客户端访问地址必须匹配证书 SAN：`shared.internal` / `*.shared.internal` 等。
- 根 CA 只签发中间 CA，不直接签发叶子（RDP 证书同样由 `ca-<env>` 签发）。
- 若要吊销整条链，删除客户端信任库中的 `root-ca.crt` 即可。
