# A computer without a screen for the trial: GNOME, KDE and sway, side by side.
ARG UBUNTU=26.04
FROM ubuntu:$UBUNTU
RUN apt-get update \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    gcc libc6-dev pkg-config libpipewire-0.3-dev libwayland-dev libwayland-bin \
    wayland-protocols plasma-wayland-protocols \
    adwaita-icon-theme breeze-cursor-theme dbus libcap2-bin libegl1 libgl1-mesa-dri pipewire \
    procps python3-dbusmock python3-gi wireplumber xdg-desktop-portal xdg-desktop-portal-gtk \
    gnome-shell xdg-desktop-portal-gnome \
    kwin-wayland plasma-workspace xdg-desktop-portal-kde \
    sway xdg-desktop-portal-wlr \
    $(. /etc/os-release; [ "$VERSION_ID" = 24.04 ] && echo qtwayland5 || echo qt6-wayland) \
  && rm -rf /var/lib/apt/lists/*
# A container may not give this right to a program, and then KWin would not start.
RUN setcap -r "$(command -v kwin_wayland)" || true
# Nothing shows notifications here, because Plasma's own shell is missing. KDE's part of the portal
# sends one, and should not wait for that.
RUN rm /usr/share/dbus-1/services/org.kde.plasma.Notifications.service
RUN useradd --create-home trial
COPY . /trial
RUN mkdir /programs && /trial/build.sh /programs
CMD ["/trial/desktop.sh"]
