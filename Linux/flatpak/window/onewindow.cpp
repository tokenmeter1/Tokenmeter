#include "onewindow.h"

#include <QLocalServer>
#include <QLocalSocket>
#include <QVariant>
#include <QWindow>

#include <unistd.h>

namespace {
// Per user, as the window is.
QString socketName() { return QStringLiteral("tokenmeter-window-") + QString::number(getuid()); }
}

bool OneWindow::askOpenWindow(const QString &page)
{
    QLocalSocket socket;
    socket.connectToServer(socketName());
    if (!socket.waitForConnected(500)) return false;
    // "page\ntoken\n". The token is the one the desktop gave whoever was clicked (a launcher sets it in the
    // environment; Plasma hands it to the icon just before the click), so the window may take the focus.
    socket.write(page.toUtf8() + '\n' + qgetenv("XDG_ACTIVATION_TOKEN") + '\n');
    socket.waitForBytesWritten(500);
    // The other side closes once it has read the request; waiting for that tells us it was heard.
    socket.waitForDisconnected(1000);
    return true;
}

void OneWindow::bringForward(QWindow *window, const QString &page, const QByteArray &token)
{
    if (!window) return;
    if (!page.isEmpty()) window->setProperty("current", page);
    // Qt's Wayland backend activates the window with the token in XDG_ACTIVATION_TOKEN, then forgets it.
    if (!token.isEmpty()) qputenv("XDG_ACTIVATION_TOKEN", token);
    if (window->visibility() == QWindow::Minimized) window->showNormal();
    else window->show();
    window->raise();
    window->requestActivate();
}

void OneWindow::serve(QWindow *window) { new OneWindow(window); }

OneWindow::OneWindow(QWindow *window) : QObject(window), m_window(window), m_server(new QLocalServer(this))
{
    // A socket left by a process that ended without closing it answers no one; it is replaced.
    if (!m_server->listen(socketName())) {
        QLocalServer::removeServer(socketName());
        m_server->listen(socketName());
    }
    connect(m_server, &QLocalServer::newConnection, this, [this] {
        while (QLocalSocket *socket = m_server->nextPendingConnection()) {
            connect(socket, &QLocalSocket::disconnected, socket, &QObject::deleteLater);
            connect(socket, &QLocalSocket::readyRead, this, [this, socket] {
                if (!socket->canReadLine()) return;
                const QString page = QString::fromUtf8(socket->readLine()).trimmed();
                QByteArray token = socket->canReadLine() || socket->waitForReadyRead(200) ? socket->readLine().trimmed() : QByteArray();
                bringForward(m_window, page, token);
                socket->disconnectFromServer();
            });
        }
    });
}
