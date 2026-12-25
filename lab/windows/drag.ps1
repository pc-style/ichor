# A window from which `try.ps1` drags the file named by its argument.
param([string]$Path)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$form = [System.Windows.Forms.Form]@{ Text = "Drag from here"; StartPosition = "Manual"; Location = "700,100"; Size = "250,200"; TopMost = $true }
$form.Add_MouseDown({
    $files = [System.Collections.Specialized.StringCollection]::new()
    [void]$files.Add($Path)
    $data = [System.Windows.Forms.DataObject]::new()
    $data.SetFileDropList($files)
    [void]$form.DoDragDrop($data, "Copy")
})
[System.Windows.Forms.Application]::Run($form)
