#!/bin/sh
# Docker mounts the container's own cgroup namespace read-only; systemd needs it writable. Only that is remounted
# (--cgroupns=private: the container's part, never the host's), then PID 1 is handed to systemd.
mount -o remount,rw /sys/fs/cgroup 2>/dev/null || { umount /sys/fs/cgroup && mount -t cgroup2 cgroup2 /sys/fs/cgroup; }
exec /lib/systemd/systemd
