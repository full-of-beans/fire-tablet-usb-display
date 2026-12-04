# Architecture

spacedesk server → macOS IPv4 → virtual Ethernet (feth) → TetherKit userspace RNDIS bridge → USB → Fire rndis0 → spacedesk viewer.

ADB enables RNDIS alongside USB debugging. TetherKit requires elevated privileges for virtual Ethernet and BPF. Observed tablet IP 192.168.42.129/24; chosen Mac IP 192.168.42.2/24. No default gateway or DNS changes required. Verify subnet overlap and actual interface before configuring. This is IP display streaming, not DisplayPort video.
