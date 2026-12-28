@echo off
setlocal
cd /d "%~dp0"
for /f "usebackq tokens=*" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VSROOT=%%i"
if not defined VSROOT exit /b 1
if not exist out mkdir out
call :compile x86 win32 || exit /b 1
call :compile x64 x64 || exit /b 1
exit /b 0

:compile
setlocal
call "%VSROOT%\Common7\Tools\VsDevCmd.bat" -arch=%1 -host_arch=x64 || exit /b 1
if not exist out\%1 mkdir out\%1
pushd out\%1
set "cc=cl /nologo /W4 /WX /O2 /MT /utf-8 /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00 /I. /I..\.."
set "cpp=%cc% /EHsc /std:c++17"
set "libs=advapi32.lib user32.lib ole32.lib oleaut32.lib uuid.lib rpcrt4.lib shell32.lib"
midl /nologo /W4 /WX /env %2 /robust /Oicf /out . /h w0.h ..\..\w0.idl || exit /b 1
%cc% /c w0_c.c || exit /b 1
if "%1"=="x64" (
  %cc% /c w0_s.c || exit /b 1
  %cpp% ..\..\Server.cpp w0_s.obj %libs% /Fe:Retongue.exe /link /subsystem:windows || exit /b 1
)
%cpp% /DW0_TRACE /LD ..\..\Service.cpp w0_c.obj %libs% /Fe:RetongueTSF.dll /link /def:..\..\Service.def || exit /b 1
%cpp% ..\..\tests\Protocol.cpp w0_c.obj %libs% userenv.lib /Fe:Protocol.exe || exit /b 1
%cpp% ..\..\tests\Host.cpp %libs% /Fe:Host.exe || exit /b 1
if "%1"=="x64" (
  rc /nologo /fo Setup.res ..\..\Setup.rc || exit /b 1
  %cpp% ..\..\Setup.cpp Setup.res %libs% taskschd.lib ntdll.lib /Fe:Retongue-0.0.4-win-test-W0-x64.exe /link /subsystem:windows || exit /b 1
  %cpp% /DW0_COUNTER ..\..\Server.cpp w0_s.obj %libs% /Fe:Instrumented.exe /link /subsystem:windows || exit /b 1
  rc /nologo /d W0_COUNTER /fo Setup.res ..\..\Setup.rc || exit /b 1
  %cpp% /DW0_TEST_SERVER ..\..\Setup.cpp Setup.res %libs% taskschd.lib ntdll.lib /Fe:TestSetup.exe /link /subsystem:windows || exit /b 1
)
popd
exit /b 0
