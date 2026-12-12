# P3 PPM -> PNG (no PIL here): powershell -File ppm2png.ps1 in.ppm out.png
Add-Type -AssemblyName System.Drawing
$t = [System.IO.File]::ReadAllText($args[0]) -split '\s+' | Where-Object { $_ -ne '' }
$w = [int]$t[1]; $h = [int]$t[2]; $i = 4
$bmp = New-Object System.Drawing.Bitmap $w, $h
for ($y = 0; $y -lt $h; $y++) { for ($x = 0; $x -lt $w; $x++) {
	$bmp.SetPixel($x, $y, [System.Drawing.Color]::FromArgb([int]$t[$i], [int]$t[$i+1], [int]$t[$i+2])); $i += 3 } }
$bmp.Save($args[1], [System.Drawing.Imaging.ImageFormat]::Png)
