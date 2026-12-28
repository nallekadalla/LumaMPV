; FluentMPV Windows Installer Script (Inno Setup 6)
; Produces a self-contained single-EXE installer: dist\FluentMPV-Setup-1.0.0.exe

#define MyAppName "FluentMPV"
#define MyAppVersion "1.0.0"
#define MyAppPublisher "nallekadalla"
#define MyAppURL "https://github.com/nallekadalla/FluentMPV"
#define MyAppExeName "mpv.exe"
#define MyProgId "FluentMPV.Media"
#define MyRegCapKey "Software\Clients\Media\FluentMPV\Capabilities"

[Setup]
AppId={{B4E8A7C2-3F19-4D6A-9E52-7C8F1A2B3D4E}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}/issues
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=FluentMPV-Setup-{#MyAppVersion}
SetupIconFile=..\assets\fluentmpv.ico
UninstallDisplayIcon={app}\fluentmpv.ico
UninstallDisplayName={#MyAppName}
LicenseFile=..\LICENSE.md
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ChangesAssociations=yes
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "fileassoc"; Description: "Register video and audio file associations & Windows Default Apps"; GroupDescription: "Windows Integration:"
Name: "resetconfig"; Description: "Reset existing configuration files to FluentMPV defaults"; GroupDescription: "Configuration:"; Flags: unchecked

[Files]
; Core mpv runtime
Source: "..\vendor\mpv\mpv.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\vendor\mpv\mpv.com"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\vendor\mpv\*.dll"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "..\vendor\mpv\mpv\fonts.conf"; DestDir: "{app}\mpv"; Flags: ignoreversion skipifsourcedoesntexist
Source: "..\assets\fluentmpv.ico"; DestDir: "{app}"; Flags: ignoreversion

; Documentation & license
Source: "..\LICENSE.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\UPSTREAM_LICENSE.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion

; Self-contained portable_config (never clobbers an existing plain mpv install)
Source: "..\vendor\yt-dlp.exe"; DestDir: "{app}\portable_config"; Flags: ignoreversion
Source: "..\vendor\ffmpeg\ffmpeg.exe"; DestDir: "{app}\portable_config"; Flags: ignoreversion skipifsourcedoesntexist
Source: "..\vendor\ffmpeg\ffprobe.exe"; DestDir: "{app}\portable_config"; Flags: ignoreversion skipifsourcedoesntexist
Source: "..\dist\fonts\*"; DestDir: "{app}\portable_config\fonts"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\dist\scripts\*"; DestDir: "{app}\portable_config\scripts"; Flags: ignoreversion recursesubdirs createallsubdirs

; User configuration files (preserved on upgrade unless "Reset existing configuration" is checked)
Source: "..\config\mpv.conf"; DestDir: "{app}\portable_config"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: not resetconfig
Source: "..\config\mpv.conf"; DestDir: "{app}\portable_config"; Flags: ignoreversion uninsneveruninstall; Tasks: resetconfig
Source: "..\config\input.conf"; DestDir: "{app}\portable_config"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: not resetconfig
Source: "..\config\input.conf"; DestDir: "{app}\portable_config"; Flags: ignoreversion uninsneveruninstall; Tasks: resetconfig
Source: "..\config\script-opts\material-osc.conf"; DestDir: "{app}\portable_config\script-opts"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: not resetconfig
Source: "..\config\script-opts\material-osc.conf"; DestDir: "{app}\portable_config\script-opts"; Flags: ignoreversion uninsneveruninstall; Tasks: resetconfig
Source: "..\config\script-opts\material-osc-menu.conf"; DestDir: "{app}\portable_config\script-opts"; Flags: onlyifdoesntexist uninsneveruninstall; Tasks: not resetconfig
Source: "..\config\script-opts\material-osc-menu.conf"; DestDir: "{app}\portable_config\script-opts"; Flags: ignoreversion uninsneveruninstall; Tasks: resetconfig
; Initial template — rewritten dynamically with actual ytdl_path in CurStepChanged(ssPostInstall)
Source: "..\config\script-opts\ytdl_hook.conf"; DestDir: "{app}\portable_config\script-opts"; Flags: onlyifdoesntexist

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\fluentmpv.ico"; Comment: "Play media with FluentMPV"
Name: "{group}\Uninstall {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\fluentmpv.ico"; Comment: "Play media with FluentMPV"; Tasks: desktopicon

[Registry]
; App Paths (uses HKA so both per-user HKCU and all-users HKLM installs work seamlessly)
Root: HKA; Subkey: "Software\Microsoft\Windows\CurrentVersion\App Paths\fluentmpv.exe"; ValueType: string; ValueName: ""; ValueData: "{app}\{#MyAppExeName}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Microsoft\Windows\CurrentVersion\App Paths\fluentmpv.exe"; ValueType: string; ValueName: "Path"; ValueData: "{app}"

; Shared ProgID for FluentMPV media files
Root: HKA; Subkey: "Software\Classes\{#MyProgId}"; ValueType: string; ValueName: ""; ValueData: "FluentMPV Media File"; Flags: uninsdeletekey; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\{#MyProgId}"; ValueType: string; ValueName: "FriendlyTypeName"; ValueData: "FluentMPV Media File"; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\{#MyProgId}\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\fluentmpv.ico,0"; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\{#MyProgId}\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "{#MyAppName}"; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\{#MyProgId}\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Tasks: fileassoc

; Supported Applications entry for Open With
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "{#MyAppName}"; Flags: uninsdeletekey; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\fluentmpv.ico,0"; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""%1"""; Tasks: fileassoc

; Windows Default Apps registration (Capabilities + RegisteredApplications)
Root: HKA; Subkey: "Software\Clients\Media\FluentMPV"; ValueType: string; ValueName: ""; ValueData: "{#MyAppName}"; Flags: uninsdeletekey; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}"; ValueType: string; ValueName: "ApplicationName"; ValueData: "{#MyAppName}"; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Modern Fluent-styled mpv media player with Light/Dark UI, hardware acceleration, and built-in yt-dlp streaming."; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}"; ValueType: string; ValueName: "ApplicationIcon"; ValueData: "{app}\fluentmpv.ico,0"; Tasks: fileassoc
Root: HKA; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "{#MyAppName}"; ValueData: "{#MyRegCapKey}"; Flags: uninsdeletevalue; Tasks: fileassoc

; Video extensions
Root: HKA; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".mp4"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".mp4"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".mkv"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".mkv"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".webm"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".webm"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".avi"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".avi"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".mov"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".mov"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".wmv"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".wmv"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.flv\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".flv"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".flv"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.m4v\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".m4v"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".m4v"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".ts"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".ts"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".m2ts"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".m2ts"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.ogv\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".ogv"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".ogv"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.3gp\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".3gp"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".3gp"; ValueData: "{#MyProgId}"; Tasks: fileassoc

; Audio extensions
Root: HKA; Subkey: "Software\Classes\.mp3\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".mp3"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".mp3"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.flac\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".flac"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".flac"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.wav\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".wav"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".wav"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.m4a\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".m4a"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".m4a"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.aac\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".aac"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".aac"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.ogg\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".ogg"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".ogg"; ValueData: "{#MyProgId}"; Tasks: fileassoc

Root: HKA; Subkey: "Software\Classes\.opus\OpenWithProgids"; ValueType: none; ValueName: "{#MyProgId}"; Flags: uninsdeletevalue; Tasks: fileassoc
Root: HKA; Subkey: "Software\Classes\Applications\fluentmpv.exe\SupportedTypes"; ValueType: string; ValueName: ".opus"; ValueData: ""; Tasks: fileassoc
Root: HKA; Subkey: "{#MyRegCapKey}\FileAssociations"; ValueType: string; ValueName: ".opus"; ValueData: "{#MyProgId}"; Tasks: fileassoc

[UninstallDelete]
Type: files; Name: "{app}\portable_config\script-opts\ytdl_hook.conf"
Type: files; Name: "{app}\portable_config\yt-dlp.exe.bak"
Type: files; Name: "{app}\portable_config\yt-dlp.exe.new"
Type: files; Name: "{app}\portable_config\ytdlp-updater-state.json"
Type: files; Name: "{app}\portable_config\ffmpeg.exe.bak"
Type: files; Name: "{app}\portable_config\ffmpeg.exe.new"
Type: files; Name: "{app}\portable_config\ffprobe.exe.bak"
Type: files; Name: "{app}\portable_config\ffprobe.exe.new"
Type: files; Name: "{app}\portable_config\scripts\thumbfast.lua.bak"
Type: files; Name: "{app}\portable_config\scripts\thumbfast.lua.new"
Type: files; Name: "{app}\portable_config\component-updater-state.json"
Type: files; Name: "{app}\portable_config\apply-mpv-update.ps1"
Type: files; Name: "{app}\mpv.exe.bak"
Type: files; Name: "{app}\mpv.com.bak"

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[Code]
procedure CurStepChanged(CurStep: TSetupStep);
var
  ScriptOptsDir: string;
  YtdlConfPath: string;
  YtdlExePath: string;
  Lines: TArrayOfString;
begin
  if CurStep = ssPostInstall then
  begin
    ScriptOptsDir := ExpandConstant('{app}\portable_config\script-opts');
    ForceDirectories(ScriptOptsDir);
    YtdlConfPath := ScriptOptsDir + '\ytdl_hook.conf';
    YtdlExePath := ExpandConstant('{app}\portable_config\yt-dlp.exe');

    SetArrayLength(Lines, 3);
    Lines[0] := '# Managed automatically by FluentMPV Setup';
    Lines[1] := '# Points mpv ytdl_hook to the self-contained bundled yt-dlp.exe';
    Lines[2] := 'ytdl_path=' + YtdlExePath;

    SaveStringsToUTF8FileWithoutBOM(YtdlConfPath, Lines, False);
  end;
end;
