# Troubleshooting

## USB networking

Android tether settings intent failed; dumpsys tethering unavailable. Connectivity dump showed RNDIS tetherable interface pattern. svc usb listed RNDIS but not ECM/NCM. Enabling rndis changed sys.usb.config and sys.usb.state to rndis,adb; rndis0 was UP with 192.168.42.129/24. Unplugging reset to adb.

macOS saw the USB device but did not attach a usable native RNDIS interface. TetherKit --list identified 1949:2005, control interface 0, data interface 1, signature e0/01/03. Do not confuse unrelated USB Ethernet adapters with the tablet.

## Failed ADB reverse experiment

Server listened on IPv4 TCP 28252. adb reverse tcp:28252 tcp:28252 succeeded; toybox nc to tablet localhost established a Mac loopback connection. Viewer manual localhost connection spun indefinitely, with no matching loopback TCP packets observed. Tunnel worked independently; viewer did not use it successfully. Localhost rejection or discovery requirements remain hypotheses.

## Diagnostics

Check adb devices, tablet rndis0, TetherKit output, route -n get 192.168.42.129, bidirectional ping and lsof -nP -iTCP:28252. Use wired Mac IP, not localhost. Disable tablet Wi-Fi to verify. Do not disable security tools or change VPN/default routes.
