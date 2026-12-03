$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$name = $env:APP_NAME
$version = $env:APP_VERSION
$assetVersion = $env:ASSET_VERSION
$bundle = (Resolve-Path 'build/windows/x64/runner/Release').Path
$output = (New-Item -ItemType Directory -Force 'build/desktop-packages').FullName
$programFiles = ${env:ProgramFiles(x86)}

# Ship the Visual C++ runtime app-local so a fresh Windows install can run it.
$vswhere = Join-Path $programFiles 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$runtime = Get-ChildItem "$vs/VC/Redist/MSVC/*/x64/Microsoft.VC143.CRT" -Directory |
    Sort-Object { [version]$_.Parent.Parent.Name } -Descending |
    Select-Object -First 1
if (-not $runtime) { throw 'Visual C++ x64 redistributable was not found' }
Copy-Item "$($runtime.FullName)/*.dll" $bundle

$iscc = Join-Path $programFiles 'Inno Setup 6/ISCC.exe'
& $iscc "/DAppName=$name" "/DAppVersion=$version" "/DAssetVersion=$assetVersion" "/DBundleDir=$bundle" "/DOutputDir=$output" 'tool/desktop/installer.iss'
$installer = Join-Path $output "$name-$assetVersion-windows-x64-setup.exe"
$installDir = Join-Path $env:RUNNER_TEMP "$name-installed"
$setup = Start-Process $installer -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/DIR=`"$installDir`"" -Wait -PassThru
if ($setup.ExitCode -ne 0) { throw "Installer exited with $($setup.ExitCode)" }

$process = Start-Process (Join-Path $installDir "$name.exe") -WorkingDirectory $installDir -PassThru
try {
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        Start-Sleep -Seconds 1
        $process.Refresh()
        if ($process.HasExited) { throw "App exited with $($process.ExitCode)" }
        if ($process.MainWindowHandle -ne 0) {
            Write-Host 'Installed Windows app opened its main window.'
            exit 0
        }
    }
    throw 'Installed Windows app did not open a window'
} finally {
    if (!$process.HasExited) { Stop-Process -Id $process.Id }
}
