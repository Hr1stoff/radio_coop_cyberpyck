@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "RADIOEXT=bin\x64\plugins\cyber_engine_tweaks\mods\radioExt"
set "STATION=%RADIOEXT%\radios\CoopRadio"
set "SOURCE=%~dp0%STATION%\metadata.json"
set "GAME=%ProgramFiles(x86)%\Steam\steamapps\common\Cyberpunk 2077"

if not exist "%SOURCE%" goto unpack
if exist "%GAME%\bin\x64\Cyberpunk2077.exe" goto check

echo The default Steam folder was not found. Open Steam, right-click Cyberpunk 2077,
echo then choose Manage ^> Browse local files and copy that folder path.
set "GAME="
set /p "GAME=Cyberpunk 2077 folder: "
set "GAME=%GAME:"=%"
if not defined GAME goto wrong_folder
if not exist "%GAME%\bin\x64\Cyberpunk2077.exe" goto wrong_folder

:check
if not exist "%GAME%\bin\x64\plugins\cyber_engine_tweaks.asi" goto missing_mods
if not exist "%GAME%\red4ext\plugins\RadioExt\RadioExt.dll" goto missing_mods
if not exist "%GAME%\%RADIOEXT%\init.lua" goto missing_mods

set "DEST=%GAME%\%STATION%"
if not exist "%DEST%\" (
    mkdir "%DEST%" || goto write_error
)
if not exist "%DEST%\metadata.json" goto install
if not exist "%DEST%\metadata.json.bak" (
    copy /Y "%DEST%\metadata.json" "%DEST%\metadata.json.bak" >nul || goto write_error
)

:install
copy /Y "%SOURCE%" "%DEST%\metadata.json" >nul || goto write_error
echo Installed. Launch Cyberpunk and choose 90.1 Coop Radio.
pause
exit /b 0

:unpack
echo Extract the entire ZIP into one folder, then run this installer again.
goto error

:wrong_folder
echo Cyberpunk2077.exe was not found at that path. Choose the root Cyberpunk 2077 folder.
goto error

:missing_mods
echo Install compatible CET, RED4ext and RadioExt in the game folder, then run this installer.
goto error

:write_error
echo Cannot write to the game folder. Close the game and run the installer as administrator,
echo or copy the archive's bin folder into the game folder in Explorer.

:error
pause
exit /b 1
