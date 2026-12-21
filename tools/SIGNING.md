# Arclet Studio release signing

Only the owner of ostapyrih/Arclet-Studio runs this once. Studio users need no keys.
Install GitHub CLI and Python 3.11+ with the Windows Python launcher. Open PowerShell in the extracted folder and run

```powershell
gh auth login --hostname github.com
.\setup_signing.cmd
```

On Linux or macOS, use a Python 3.11+ virtual environment, install `python -m pip install "cryptography>=41"`, sign in with GitHub CLI and run `python tools/setup_signing.py` from the repository root.

Use a GitHub account allowed to manage Actions secrets and variables. Choose a long unique backup passphrase. Store it separately from an offline copy of `~/.arclet/signing/studio-release.pem`. Never upload the PEM or share the passphrase.

The script registers the public Ed25519 key as ARCLET_RELEASE_PUB and sends the private key to the ARCLET_RELEASE_KEY Actions secret through stdin. It stops if the secret exists. After interruption, retry with the same backup. Keep the public key stable across releases. Restrict changes to release workflows and trusted branches. Anyone able to run arbitrary workflows with repository secrets could access the signing key. Setup publishes nothing.

## Українською

Це одноразове налаштування для власника ostapyrih/Arclet-Studio. Гравцям і користувачам Studio ключі не потрібні. Встанови GitHub CLI і Python 3.11 або новіший із Python Launcher. Відкрий PowerShell у розпакованій папці й виконай дві команди вище. Потрібен доступ до секретів і змінних GitHub Actions.

Придумай довгу унікальну парольну фразу. Збережи резервну копію `%USERPROFILE%\.arclet\signing\studio-release.pem` офлайн, а пароль окремо. Нікому їх не надсилай.

Скрипт створює ключ Ed25519, записує публічну частину у змінну ARCLET_RELEASE_PUB і передає приватну через стандартний ввід у секрет ARCLET_RELEASE_KEY. Якщо секрет уже існує, скрипт зупиниться. Після обриву запусти його знову з тією самою копією ключа. Обмеж доступ до змін у GitHub Actions, бо робочі процеси з доступом до секретів можуть читати ключ. Скрипт нічого не публікує.
