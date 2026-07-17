<#
.SYNOPSIS
  ADB Device Selector and APK Installer with Flavor Support
#>

# 强制使用UTF-8编码
[console]::InputEncoding = [System.Text.Encoding]::UTF8
[console]::OutputEncoding = [System.Text.Encoding]::UTF8

#region Functions

function Select-Device {
    # 获取设备列表并跳过标题行
    $rawDevices = adb devices | Select-Object -Skip 1

    # 使用更可靠的方法提取设备ID
    $devices = @()
    foreach ($line in $rawDevices) {
        $trimmedLine = $line.Trim()
        if (-not $trimmedLine) { continue }

        # 按空白分割行，确保状态是'device'
        $fields = $trimmedLine -split '\s+', 3
        if ($fields.Count -ge 2 -and $fields[1] -eq 'device') {
            $devices += $fields[0]
        }
    }

    if (-not $devices) {
        Write-Host "[ERROR] No connected devices!" -ForegroundColor Red
        exit 1
    }

    $index = 0
    $count = $devices.Count
    $esc = 27
    $enter = 13

    [System.Console]::CursorVisible = $false

    try {
        while ($true) {
            Clear-Host
            Write-Host "`n=== Select Device ===`n"

            for ($i = 0; $i -lt $count; $i++) {
                if ($i -eq $index) {
                    Write-Host " [$($i+1)] $($devices[$i])" -ForegroundColor Green
                } else {
                    Write-Host " [$($i+1)] $($devices[$i])"
                }
            }

            $key = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
            switch ($key.VirtualKeyCode) {
                38 { $index = [Math]::Max(0, $index - 1) }    # Up
                40 { $index = [Math]::Min($count - 1, $index + 1) } # Down
                13 { return $devices[$index] }                # Enter
                27 { exit }                                   # Esc
            }
        }
    }
    finally {
        [System.Console]::CursorVisible = $true
    }
}

function Find-APK {
     $basePath = ".\build\app\outputs\flutter-apk\"
    # 查找所有以release.apk结尾的APK文件
    $apkFiles = Get-ChildItem -Path $basePath -Filter *release.apk -Recurse -File |
                Where-Object {
                    $_.FullName -notlike "*test*" -and
                    $_.Name -notmatch '(^|-)debug\.apk$'
                }

    if ($apkFiles.Count -eq 0) {
        Write-Host "[ERROR] No release APK files found!" -ForegroundColor Red
        exit 1
    }

    # 按路径分组显示
    $groupedApks = $apkFiles | Group-Object { $_.Directory.Name }

    # 如果只有一个分组且只有一个文件，直接返回
    if ($groupedApks.Count -eq 1 -and $groupedApks[0].Count -eq 1) {
        return $groupedApks[0].Group[0].FullName
    }

    # 多文件选择
    $index = 0
    $count = $apkFiles.Count
    [System.Console]::CursorVisible = $false

    try {
        while ($true) {
            Clear-Host
            Write-Host "`n=== Select APK Flavor ===`n"
            Write-Host "Found $($apkFiles.Count) release APK files:`n"

            # 显示分组信息
#            foreach ($group in $groupedApks) {
#                Write-Host "Flavor: $($group.Name)" -ForegroundColor Cyan
#                foreach ($file in $group.Group) {
#                    $relativePath = $file.FullName.Replace((Get-Location).Path, "").TrimStart("\")
#                    Write-Host "  - $relativePath"
#                }
#                Write-Host ""
#            }
#
            # 显示文件列表供选择
            for ($i = 0; $i -lt $count; $i++) {
                $relativePath = $apkFiles[$i].FullName.Replace((Get-Location).Path, "").TrimStart("\")
                if ($i -eq $index) {
                    Write-Host " [$($i+1)] $relativePath" -ForegroundColor Green
                } else {
                    Write-Host " [$($i+1)] $relativePath"
                }
            }

            $key = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
            switch ($key.VirtualKeyCode) {
                38 { $index = [Math]::Max(0, $index - 1) }    # Up
                40 { $index = [Math]::Min($count - 1, $index + 1) } # Down
                13 { return $apkFiles[$index].FullName }      # Enter
                27 { exit }                                   # Esc
            }
        }
    }
    finally {
        [System.Console]::CursorVisible = $true
    }
}
#endregion

# Main Execution
try {
    # Select device
    $device = Select-Device

    # Find APK
    $apkPath = Find-APK

    # Install APK
    Write-Host "`nInstalling $([System.IO.Path]::GetFileName($apkPath)) to $device ..." -ForegroundColor Yellow
    adb -s $device install -r $apkPath

    if ($LASTEXITCODE -eq 0) {
        Write-Host "`n[SUCCESS] Installation completed!" -ForegroundColor Green
    } else {
        Write-Host "`n[ERROR] Installation failed (Code: $LASTEXITCODE)" -ForegroundColor Red
    }
}
catch {
    Write-Host "`n[FATAL ERROR] $($_.Exception.Message)" -ForegroundColor Red
}
