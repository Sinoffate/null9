# A desktop for trial.py. desktop.sh builds and starts it.
ARG BASE=ubuntu:26.04
FROM $BASE
ARG DESKTOP
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    dbus dbus-user-session gcc-mingw-w64-x86-64-win32 gir1.2-gtk-3.0 libpam-systemd \
    libxres1 procps python3-gi systemd-sysv wine wine64 xvfb \
    $(case $DESKTOP in \
      gnome) echo gdm3 gnome-shell xwayland ;; \
      kde) echo breeze kactivitymanagerd kde-config-screenlocker kwin-wayland \
        plasma-desktop plasma-workspace xwayland ;; \
      kde-x11) echo breeze kactivitymanagerd kwin-x11 plasma-desktop plasma-workspace ;; \
      gnome-x11) echo gdm3 gnome-shell ;; \
    esac)
# Without real devices these only wait or fail. KDE asks for a right that a container lacks.
RUN systemctl mask systemd-udevd systemd-resolved getty@tty1 console-getty && \
    systemctl set-default multi-user.target && \
    { ! [ -e /usr/bin/kwin_wayland ] || setcap -r /usr/bin/kwin_wayland || true; } && \
    { userdel --remove ubuntu 2>/dev/null || true; } && \
    useradd --create-home --uid 1000 --shell /bin/bash player
RUN mkdir -p /var/lib/systemd/linger && touch /var/lib/systemd/linger/player && \
    mkdir -p /home/player/.config && \
    printf '[Daemon]\nAutolock=false\nTimeout=0\n' > /home/player/.config/kscreenlockerrc && \
    chown -R player: /home/player
COPY front.py game.c trial.py window.py xlib.py /trial/
RUN x86_64-w64-mingw32-gcc -O2 -mwindows -o /trial/game.exe /trial/game.c -lgdi32
CMD ["/sbin/init"]
