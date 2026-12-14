' Fusion Close launcher: starts the script hidden, with the UAC prompt.
' No console window stays open.

Dim sh, fso, here, scriptPath
Set sh = CreateObject("Shell.Application")
Set fso = CreateObject("Scripting.FileSystemObject")
here = fso.GetParentFolderName(WScript.ScriptFullName)
scriptPath = here & "\Fusion-Close.ps1"

sh.ShellExecute "powershell.exe", "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & scriptPath & """", here, "runas", 0
