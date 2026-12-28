# mt7921-windows-wifi-fix

The MediaTek MT7921 is a Wi-Fi 6 card found in many laptops. On mine, an ASUS TUF F15, it keeps dying in Windows. Sometimes Wi-Fi still says "connected" but nothing loads. Sometimes every network disappears. On bad days the card itself vanishes from Device Manager, and only a reboot brings it back.

This project notices when that happens and gets the card working again, without a reboot.

## How it works

Windows already notices when the card fails and writes it to the event log. A scheduled task waits for those events, so nothing runs in the background and nothing polls.

| What goes wrong | What it does |
| --- | --- |
| Connected, but the router doesn't answer | Restarts the card |
| No networks visible | Restarts the card |
| Driver fails to start | Restarts it, up to three times |
| Card gone from Device Manager | Rescans the PCIe bus, then restarts the slot the card sits in |

It checks before it acts. If the router answers, other networks are visible or you turned Wi-Fi off yourself, it does nothing. It also stops after four resets in ten minutes, so a router outage doesn't turn into a loop.

A restart takes a few seconds. Bringing back a missing card took 8 to 21 seconds in my tests. Windows can need around half a minute to notice a dead connection, so there's also a **Reset-WiFi** shortcut in the Start menu for when you notice first.

## Install

Download the [ZIP](../../archive/refs/heads/main.zip), extract it, and run this in the folder:

```powershell
powershell -ExecutionPolicy Bypass -File Install.ps1
```

It asks for administrator rights once. After that the automatic resets run without prompts. Every reset and its reason goes into `C:\ProgramData\Reset-WiFi\log.txt`. `Uninstall.ps1` removes everything.

## What it can't fix

It recovers from the failure but doesn't cure it. My laptop logs thousands of PCIe errors from the card's slot, which points to a bad connection or a failing card, and going back to an older driver didn't stop the drops. If yours fails when you move the laptop, try reseating the card.

I've only tested it on my own laptop with Windows 11. It looks for `PCI\VEN_14C3&DEV_7961`, so it won't touch any other Wi-Fi card.

## License

[MIT](LICENSE)
