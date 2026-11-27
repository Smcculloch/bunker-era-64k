@echo off
rem Builds build\bunker.exe: x64, no C runtime, no packer.
setlocal
cd /d "%~dp0"

set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
for /f "usebackq delims=" %%i in (`"%VSWHERE%" -latest -products * -property installationPath`) do set "VSROOT=%%i"
if not defined VSROOT (echo Visual Studio not found & exit /b 1)
call "%VSROOT%\VC\Auxiliary\Build\vcvars64.bat" >nul 2>nul || exit /b 1

if not exist build mkdir build

rem Shaders are embedded minified (comments and whitespace stripped).
for %%s in (scene post) do (
    pwsh -NoProfile -File tools\minify.ps1 src\%%s.glsl build\%%s.min.glsl || exit /b 1
)

rc /nologo /i src /i build /fo build\app.res src\app.rc || exit /b 1

cl /nologo /c /O1 /GS- /Gy /W3 /Fobuild\main.obj src\main.c || exit /b 1

link /nologo /OUT:build\bunker.exe /ENTRY:entry /SUBSYSTEM:WINDOWS ^
    /NODEFAULTLIB /MANIFEST:NO /INCREMENTAL:NO /OPT:REF /OPT:ICF ^
    build\main.obj build\app.res ^
    kernel32.lib user32.lib gdi32.lib opengl32.lib || exit /b 1

for %%f in (build\bunker.exe) do echo build\bunker.exe: %%~zf bytes (limit 65536)
