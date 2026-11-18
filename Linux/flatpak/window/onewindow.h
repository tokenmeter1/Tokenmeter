// One Tokenmeter window at a time, whichever process opened it: the app launcher's tokenmeter-window, or the
// notification area icon (--tray). The process showing the window listens on a local socket; another one that
// would open a window asks it to show its own instead (on the page asked for) and opens none.
#pragma once

#include <QObject>
#include <QPointer>
#include <QString>

class QLocalServer;
class QWindow;

class OneWindow : public QObject
{
    Q_OBJECT
public:
    // Asks the process with the window open to bring it forward, on `page` ("" leaves its page as it is). True when
    // one answered, so the caller opens no window of its own.
    static bool askOpenWindow(const QString &page);

    // Brings `window` forward when another process asks, for as long as it lives.
    static void serve(QWindow *window);

    // Shows, raises and focuses `window`, on `page` when one is named. `token` is a Wayland activation token handed
    // on by whoever was clicked, which lets the compositor give the window focus.
    static void bringForward(QWindow *window, const QString &page, const QByteArray &token = QByteArray());

private:
    explicit OneWindow(QWindow *window);
    QPointer<QWindow> m_window;
    QLocalServer *m_server;
};
