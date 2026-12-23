# publish.ps1 — Publica una nueva versión de DiabloBox Player
# Uso: .\publish.ps1
# Requisitos: gh CLI instalado y autenticado (gh auth login)
# Opcional: Inno Setup (winget install JRSoftware.InnoSetup) para el instalador .exe

$ErrorActionPreference = "Stop"
$flutter = "C:\Users\osmel\flutter\bin\flutter.bat"

Write-Host "🎮 DiabloBox Player — Publicador de versiones" -ForegroundColor Cyan
Write-Host ""

# 1. Leer versión actual de pubspec.yaml
$pubspec = Get-Content pubspec.yaml -Raw
$versionMatch = [regex]::Match($pubspec, 'version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)')
if (-not $versionMatch.Success) {
    Write-Host "❌ No se pudo leer la versión actual de pubspec.yaml" -ForegroundColor Red
    exit 1
}
$major = [int]$versionMatch.Groups[1].Value
$minor = [int]$versionMatch.Groups[2].Value
$patch = [int]$versionMatch.Groups[3].Value
$build = [int]$versionMatch.Groups[4].Value

$currentVersion = "$major.$minor.$patch+$build"
Write-Host "📦 Versión actual: $currentVersion" -ForegroundColor Yellow
Write-Host ""

# 2. Proponer nueva versión (incrementa patch + build)
$newPatch = $patch + 1
$newBuild = $build + 1
$suggested = "$major.$minor.$newPatch+$newBuild"

$input_version = Read-Host "Nueva versión (Enter para $suggested, o escribe X.Y.Z+NNN)"
if ([string]::IsNullOrWhiteSpace($input_version)) {
    $input_version = $suggested
}

$vMatch = [regex]::Match($input_version, '^(\d+)\.(\d+)\.(\d+)\+(\d+)$')
if (-not $vMatch.Success) {
    Write-Host "❌ Formato inválido. Usa X.Y.Z+NNN" -ForegroundColor Red
    exit 1
}

$nMajor = $vMatch.Groups[1].Value
$nMinor = $vMatch.Groups[2].Value
$nPatch = $vMatch.Groups[3].Value
$nBuild = $vMatch.Groups[4].Value

if ([int]$nBuild -le $build) {
    Write-Host "⚠️  El build $nBuild debe ser mayor que $build (actual). Abortando." -ForegroundColor Red
    exit 1
}

$newVersion = "$nMajor.$nMinor.$nPatch+$nBuild"
$tag = "v$newVersion"

Write-Host ""
Write-Host "🚀 Publicando versión: $newVersion (tag: $tag)" -ForegroundColor Green
Write-Host ""

# 3. Actualizar pubspec.yaml
$newPubspec = $pubspec -replace 'version:\s*\d+\.\d+\.\d+\+\d+', "version: $newVersion"
Set-Content pubspec.yaml -Value $newPubspec -NoNewline
Write-Host "✅ pubspec.yaml actualizado" -ForegroundColor Green

# 4. Pedir notas de la release
$notes = Read-Host "Notas de la release (o Enter para 'Build $nBuild')"
if ([string]::IsNullOrWhiteSpace($notes)) {
    $notes = "Build $nBuild"
}
$releaseBody = "build: $nBuild`n`n$notes"

# 5. Compilar
Write-Host ""
Write-Host "🔨 Compilando APK..." -ForegroundColor Cyan
& $flutter build apk --release --dart-define=APP_BUILD=$nBuild
if ($LASTEXITCODE -ne 0) { Write-Host "❌ Build APK falló" -ForegroundColor Red; exit 1 }

Write-Host "🔨 Compilando Windows..." -ForegroundColor Cyan
& $flutter build windows --release
if ($LASTEXITCODE -ne 0) { Write-Host "❌ Build Windows falló" -ForegroundColor Red; exit 1 }

# 6. Preparar artefactos
$apkSrc = "build\app\outputs\flutter-apk\app-release.apk"
$apkDst = "DiabloBox-Android.apk"
Copy-Item $apkSrc $apkDst -Force
Write-Host "✅ APK preparado: $apkDst" -ForegroundColor Green

# Comprimir Windows (portable — para auto-update dentro de la app)
$winSrc = "build\windows\x64\runner\Release\*"
$winDst = "DiabloBox-Windows.zip"
Compress-Archive -Path $winSrc -DestinationPath $winDst -Force
Write-Host "✅ ZIP Windows preparado: $winDst" -ForegroundColor Green

# 7. Compilar instalador Inno Setup (.exe — para instalación limpia)
$issc = "C:\Users\osmel\AppData\Local\Programs\Inno Setup 6\ISCC.exe"
$setupExe = "DiabloBox-Setup.exe"
$setupOk = $false
if (Test-Path $issc) {
    Write-Host ""
    Write-Host "📦 Compilando instalador Inno Setup..." -ForegroundColor Cyan
    if (Test-Path "setup.iss") {
        $issContent = Get-Content setup.iss -Raw
        $issContent = $issContent -replace 'AppVersion=\d+\.\d+\.\d+', "AppVersion=$nMajor.$nMinor.$nPatch"
        Set-Content setup.iss -Value $issContent -NoNewline
        & $issc setup.iss 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $issOut = "build\windows_installer_output\DiabloBox-Setup.exe"
            if (Test-Path $issOut) {
                Copy-Item $issOut $setupExe -Force
                $setupOk = $true
                Write-Host "✅ Instalador listo: $setupExe" -ForegroundColor Green
            } else {
                Write-Host "⚠️  ISCC terminó pero no generó el exe esperado" -ForegroundColor Yellow
            }
        } else {
            Write-Host "⚠️  ISCC falló — se publica sin instalador" -ForegroundColor Yellow
        }
    } else {
        Write-Host "⚠️  setup.iss no encontrado — crea el script primero" -ForegroundColor Yellow
    }
} else {
    Write-Host ""
    Write-Host "ℹ️  Inno Setup no instalado — publicando sin instalador .exe" -ForegroundColor Yellow
    Write-Host "   Para añadirlo: winget install JRSoftware.InnoSetup" -ForegroundColor DarkGray
}

# 8. Verificar gh CLI
try {
    $null = Get-Command gh -ErrorAction Stop
} catch {
    Write-Host "❌ 'gh' CLI no instalado. Instálalo: winget install GitHub.cli" -ForegroundColor Red
    Write-Host "   Después: gh auth login" -ForegroundColor Yellow
    exit 1
}

# 9. Git commit + push + tag
Write-Host ""
Write-Host "📤 Git commit + push..." -ForegroundColor Cyan
$ErrorActionPreference = "Continue"
git add .
git commit -m "release $newVersion" 2>&1 | Out-Null
git push 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "❌ git push falló (¿archivo >100MB en el commit? revisa .gitignore)" -ForegroundColor Red
    $ErrorActionPreference = "Stop"
    exit 1
}
git tag $tag 2>&1 | Out-Null
git push origin $tag 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "❌ push del tag falló" -ForegroundColor Red
    $ErrorActionPreference = "Stop"
    exit 1
}
$ErrorActionPreference = "Stop"
Write-Host "✅ Tag $tag publicado" -ForegroundColor Green

# 10. Crear GitHub Release
Write-Host ""
Write-Host "🚀 Creando GitHub Release..." -ForegroundColor Cyan
$title = "Build $nBuild"
$releaseBody | Out-File -Encoding utf8 .release_notes.tmp

$assets = @($apkDst, $winDst)
if ($setupOk) { $assets += $setupExe }

$ErrorActionPreference = "Continue"
gh release create $tag @assets --title $title --notes-file .release_notes.tmp --latest
$ghExit = $LASTEXITCODE
$ErrorActionPreference = "Stop"
Remove-Item .release_notes.tmp -ErrorAction SilentlyContinue

if ($ghExit -eq 0) {
    Write-Host ""
    Write-Host "🎉 ¡Publicado con éxito!" -ForegroundColor Green
    Write-Host "   Tag: $tag" -ForegroundColor White
    Write-Host "   Release: https://github.com/osmellpaez93-prog/Diablobox-Player/releases/tag/$tag" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "📱 Assets publicados:" -ForegroundColor Yellow
    Write-Host "   • $apkDst — Android" -ForegroundColor White
    Write-Host "   • $winDst — Windows portable (auto-update)" -ForegroundColor White
    if ($setupOk) {
        Write-Host "   • $setupExe — Windows instalador" -ForegroundColor White
    }
    Write-Host ""
    Write-Host "Las apps instaladas detectarán la actualización al abrir 'Check for updates'" -ForegroundColor Yellow
} else {
    Write-Host "❌ gh release falló. Puedes crearla manualmente:" -ForegroundColor Red
    Write-Host "   gh release create $tag $($assets -join ' ') --title '$title' --notes-file notas.txt" -ForegroundColor Yellow
}