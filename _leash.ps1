param([int]$Port = 7777)

# Background "leash" for TencentTranslation.
#
# Holds a TCP connection to the device control socket through adb. While this
# connection stays open the device runs the HTTP translation server. This
# process is launched DETACHED and hidden by start_server.bat, so it outlives
# the launcher window. It returns (and the device then stops the server) only
# when the connection drops — i.e. the USB cable is disconnected, adb is
# killed, or the forward is removed.

$ok = $false
for ($i = 0; $i -lt 60 -and -not $ok; $i++) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $c.Connect('127.0.0.1', $Port)
        $ok = $true
    } catch {
        Start-Sleep -Milliseconds 500
    }
}
if (-not $ok) { exit 1 }

try {
    $s = $c.GetStream()
    # ReadByte() blocks until a byte arrives or the stream hits EOF (-1). The
    # device never sends data, so this simply waits until the adb link goes away.
    while ($s.ReadByte() -ne -1) { }
} catch {
} finally {
    $c.Close()
}
