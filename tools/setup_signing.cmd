@echo off
setlocal
where gh >nul 2>&1 || (echo Install GitHub CLI first. & exit /b 1)
gh auth status --hostname github.com || (echo Run gh auth login first. & exit /b 1)
set "VENV=%LOCALAPPDATA%\Arclet\signing-env"
py -3 -c "import sys; sys.exit(sys.version_info < (3,11))" || (echo Install Python 3.11 or newer with the Python launcher. & exit /b 1)
py -3 -m venv "%VENV%" || exit /b 1
"%VENV%\Scripts\python.exe" -m pip install --only-binary=:all: "cryptography>=41" || exit /b 1
"%VENV%\Scripts\python.exe" "%~dp0setup_signing.py"
exit /b %errorlevel%
