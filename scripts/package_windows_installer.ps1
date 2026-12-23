$ErrorActionPreference = "Stop"

# One-click Windows build & Inno Setup installer script (run on Windows 11 with .NET 9 + Rust + Inno Setup 6)
$RepoRoot = Resolve-Path "$PSScriptRoot\.."
$PublishDir = "$RepoRoot\apps\windows\publish\win-x64"

Write-Host "[1/3] Building xuansi_core.dll (Rust Release)..."
Push-Location "$RepoRoot\rust"
cargo build -p xuansi-core --release
Pop-Location

Write-Host "[2/3] Publishing WinUI 3 XuanSiDesk.App (self-contained win-x64)..."
Push-Location "$RepoRoot\apps\windows"
dotnet publish XuanSiDesk.App\XuanSiDesk.App.csproj `
  -c Release `
  -r win-x64 `
  --self-contained true `
  -p:Platform=x64 `
  -p:WindowsPackageType=None `
  -o "$PublishDir"
Copy-Item "$RepoRoot\rust\target\release\xuansi_core.dll" "$PublishDir\xuansi_core.dll" -Force
Pop-Location

Write-Host "[3/3] Compiling one-click Setup.exe with Inno Setup (ISCC)..."
$iscc = Get-Command iscc -ErrorAction SilentlyContinue
if (-not $iscc) {
    $defaultIscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
    if (Test-Path $defaultIscc) { $iscc = $defaultIscc } else { throw "Inno Setup 6 (ISCC.exe) not found. Install via: choco install innosetup -y" }
}
& $iscc "$RepoRoot\packaging\windows\XuanSiDesk.iss"
Write-Host "✅ Windows Installer built in $RepoRoot\BuildArtifacts\"
