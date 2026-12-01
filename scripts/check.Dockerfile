# The image scripts/check.sh runs in: Swift's own image with what the checks use besides the compiler. The
# service tests ask over HTTP and stand in for servers with Python; the KDE app's pages are opened with Qt's qml
# tool on a display of their own.
ARG BASE=swift:6.2-noble
FROM ${BASE}
RUN apt-get update -qq \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
        curl python3 procps ca-certificates \
        qml-qt6 'qml6-module-qtquick*' 'qml6-module-qtqml*' qml6-module-qtcore qml6-module-qt-labs-settings \
        fonts-dejavu-core xvfb xdotool \
    && rm -rf /var/lib/apt/lists/*
