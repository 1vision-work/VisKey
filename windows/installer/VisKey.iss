; SPDX-License-Identifier: BSD-3-Clause
; Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
; Inno Setup script for VisKey for Windows.
; Optional: the portable zip is the primary download. Built by .github/workflows/windows.yml:
;   iscc /DAppVersion=1.1.0-beta.5 /DAppVersionNumeric=1.1.0 /DSourceExe=build\Release\VisKey.exe /DRepoRoot=. /DLicenseTxt=build\LICENSE.txt /Odist windows\installer\VisKey.iss
; LicenseTxt must be a UTF-8 copy of LICENSE WITH a BOM (Inno Setup shows a BOM-less UTF-8 licence
; page as mojibake, and LICENSE contains the Vietnamese copyright holder's name). Local builds make it with:
;   powershell -NoProfile -Command "[IO.File]::WriteAllText('build\LICENSE.txt', [IO.File]::ReadAllText('LICENSE', [Text.Encoding]::UTF8), (New-Object Text.UTF8Encoding $true))"
; AppVersion is the output of scripts/viskey_version.sh (the release tag without the leading v),
; AppVersionNumeric that of scripts/viskey_version.sh --numeric (for the installer's VERSIONINFO).
;
; Installs per user by default (no admin prompt) into %LOCALAPPDATA%\Programs\VisKey; the user may pick
; "all users" (Program Files) in the dialog. Settings live in HKCU\Software\VisKey.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef AppVersionNumeric
  ; x.y.z part of AppVersion (VersionInfoVersion only accepts numbers).
  #if Pos("-", AppVersion) > 0
    #define AppVersionNumeric Copy(AppVersion, 1, Pos("-", AppVersion) - 1)
  #elif Pos("+", AppVersion) > 0
    #define AppVersionNumeric Copy(AppVersion, 1, Pos("+", AppVersion) - 1)
  #else
    #define AppVersionNumeric AppVersion
  #endif
#endif
#ifndef RepoRoot
  #define RepoRoot "..\.."
#endif
; Without /DLicenseTxt (see the header) the BOM-less LICENSE is used and the licence page shows the
; copyright holder's name garbled.
#ifndef LicenseTxt
  #define LicenseTxt RepoRoot + "\LICENSE"
  #pragma warning "LicenseTxt not set: pass /DLicenseTxt=<UTF-8-with-BOM copy of LICENSE> (see the header of VisKey.iss)"
#endif
#ifndef SourceExe
  #define SourceExe RepoRoot + "\build\Release\VisKey.exe"
#endif

[Setup]
AppId={{4298D436-993C-44E9-8944-6FD33424EBEE}
AppName=VisKey
AppVersion={#AppVersion}
AppVerName=VisKey {#AppVersion}
AppPublisher=1VISION
AppPublisherURL=https://github.com/1vision-work/VisKey
AppSupportURL=https://github.com/1vision-work/VisKey/issues
AppUpdatesURL=https://github.com/1vision-work/VisKey/releases
AppCopyright=Copyright (c) 2026, Ngô Tiến Đạt (1VISION). BSD-3-Clause.
DefaultDirName={autopf}\VisKey
DefaultGroupName=VisKey
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
LicenseFile={#LicenseTxt}
OutputBaseFilename=VisKey-{#AppVersion}-Windows-Setup
SetupIconFile={#RepoRoot}\windows\res\VisKey.ico
Uninstallable=yes
UninstallDisplayName=VisKey {#AppVersion}
UninstallDisplayIcon={app}\VisKey.exe,0
; Properties of VisKey-<version>-Windows-Setup.exe itself (same values as windows/res/VisKey.rc).
VersionInfoVersion={#AppVersionNumeric}
VersionInfoProductVersion={#AppVersionNumeric}
VersionInfoTextVersion={#AppVersion}
VersionInfoProductTextVersion={#AppVersion}
VersionInfoCompany=1VISION
VersionInfoProductName=VisKey
VersionInfoDescription=VisKey Setup - Vietnamese input method (Telex/VNI)
VersionInfoCopyright=Copyright (c) 2026, Ngô Tiến Đạt (1VISION). BSD-3-Clause.
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "startup"; Description: "Khởi động VisKey cùng Windows (Start with Windows)"; Flags: unchecked
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#LicenseTxt}"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion
Source: "{#RepoRoot}\windows\README-Windows.txt"; DestDir: "{app}"; Flags: ignoreversion isreadme

[InstallDelete]
; Older versions installed the exe as VisKey64.exe (stopped in PrepareToInstall below).
Type: files; Name: "{app}\VisKey64.exe"

[Icons]
Name: "{autoprograms}\VisKey"; Filename: "{app}\VisKey.exe"
Name: "{autodesktop}\VisKey"; Filename: "{app}\VisKey.exe"; Tasks: desktopicon

[Registry]
; Same Run value VisKey.exe writes itself ("Tự khởi động VisKey cùng hệ điều hành Windows").
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "VisKey"; ValueData: """{app}\VisKey.exe"""; Tasks: startup
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "VisKey"; Flags: uninsdeletevalue dontcreatekey
; Keep the in-app checkbox consistent with the startup task.
Root: HKCU; Subkey: "Software\VisKey"; ValueType: dword; ValueName: "LaunchAtStartup"; ValueData: "1"; Tasks: startup
Root: HKCU; Subkey: "Software\VisKey"; Flags: uninsdeletekeyifempty

[Run]
Filename: "{app}\VisKey.exe"; Description: "{cm:LaunchProgram,VisKey}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{sys}\taskkill.exe"; Parameters: "/IM VisKey.exe /F"; Flags: runhidden; RunOnceId: "StopVisKey"

[Code]
// An older install still running as VisKey64.exe would keep its file locked and its hooks active.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/IM VisKey64.exe /F', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := '';
end;
