# publish.ps1 — Publica una nueva versión de DiabloBox Player
# Uso: .\publish.ps1
# Requisitos: gh CLI instalado y autenticado (gh auth login)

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
$releaseBody = "build: $nBuild

$notes"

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

# Comprimir Windows
$winSrc = "build\windows\x64\runner\Release\*"
$winDst = "DiabloBox-Windows.zip"
Compress-Archive -Path $winSrc -DestinationPath $winDst -Force
Write-Host "✅ ZIP Windows preparado: $winDst" -ForegroundColor Green

# 7. Verificar gh CLI
try {
    $null = Get-Command gh -ErrorAction Stop
} catch {
    Write-Host "❌ 'gh' CLI no instalado. Instálalo: winget install GitHub.cli" -ForegroundColor Red
    Write-Host "   Después: gh auth login" -ForegroundColor Yellow
    exit 1
}

# 8. Git commit + push + tag
Write-Host ""
Write-Host "📤 Git commit + push..." -ForegroundColor Cyan
git add .
git commit -m "release $newVersion" 2>&1 | Out-Null
git push 2>&1 | Out-Null

git tag $tag
git push origin $tag 2>&1 | Out-Null
Write-Host "✅ Tag $tag publicado" -ForegroundColor Green

# 9. Crear GitHub Release
Write-Host ""
Write-Host "🚀 Creando GitHub Release..." -ForegroundColor Cyan
$title = "Build $nBuild"
$tmpNotes = "$releaseBody" | Out-File -Encoding utf8 .release_notes.tmp
gh release create $tag $apkDst $winDst --title $title --notes-file .release_notes.tmp --latest
$ghExit = $LASTEXITCODE
Remove-Item .release_notes.tmp -ErrorAction SilentlyContinue

if ($ghExit -eq 0) {
    Write-Host ""
    Write-Host "🎉 ¡Publicado con éxito!" -ForegroundColor Green
    Write-Host "   Tag: $tag" -ForegroundColor White
    Write-Host "   Release: https://github.com/osmellpaez93-prog/Diablobox-Player/releases/tag/$tag" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "📱 Las apps instaladas detectarán la actualización al abrir 'Check for updates'" -ForegroundColor Yellow
} else {
    Write-Host "❌ gh release falló. Puedes crearla manualmente:" -ForegroundColor Red
    Write-Host "   gh release create $tag $apkDst $winDst --title '$title' --notes-file notas.txt" -ForegroundColor Yellow
}
