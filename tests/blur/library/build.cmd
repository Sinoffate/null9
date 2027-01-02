@echo off
rem Builds through.cpp with the guard and our media library, on Windows.
rem
rem   library\build.cmd <folder that holds the unpacked library>
setlocal
for /d %%i in ("%~f1\*") do set "library=%%i"
cd /d "%~dp0.."
cargo build --release --locked || exit /b 1
for /f "usebackq delims=" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath`) do call "%%i\VC\Auxiliary\Build\vcvars64.bat" || exit /b 1
copy "%library%\lib\libwebrtc.dll" target\ || exit /b 1
cl /nologo /std:c++17 /O2 /EHsc /MD /W3 /WX /DWIN32 /DNOMINMAX /DWIN32_LEAN_AND_MEAN /DLIB_WEBRTC_API_DLL /DRTC_DESKTOP_DEVICE /external:W0 /external:I "%library%\include" /I ..\..\app\packages\camera_background\native library\through.cpp /Fe:target\through.exe /Fo:target\through.obj target\release\blur.lib "%library%\lib\libwebrtc.dll.lib" kernel32.lib ntdll.lib userenv.lib ws2_32.lib dbghelp.lib advapi32.lib bcrypt.lib synchronization.lib || exit /b 1
