// Tokenmeter's icon in the notification area (KDE's system tray, or any desktop with StatusNotifierItem):
// `tokenmeter-window --tray`. See tray.cpp.
#pragma once

#include <QIcon>
#include <QJsonObject>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QTimer>

#include <functional>

class QAction;
class QMenu;
class QNetworkAccessManager;
class QQmlApplicationEngine;
class QQuickWindow;
class QSystemTrayIcon;

class Tray : public QObject
{
    Q_OBJECT
public:
    // `page` is the window's main.qml, opened in this process when the icon is clicked.
    Tray(QQmlApplicationEngine *engine, const QString &page, QObject *parent = nullptr);

    // The gauge, as the icon draws it: `level` 0 to 1, dimmed when no server is online, with an amber dot when
    // Insights has a high-priority finding.
    static QIcon gauge(double level, bool active, bool alert, const QColor &ink);

    // The file that starts the icon at login (~/.config/autostart/tokenmeter-tray.desktop).
    static QString autostartFile();
    // Whether that file starts it: it is there and not turned off (Hidden=true).
    static bool startsAtLogin();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    void refresh();
    void refreshInsights();
    void read(const QString &path, std::function<void(const QJsonObject &)> done);
    void update();
    void rebuildMenu();
    QStringList liveTexts() const;
    void openWindow(const QString &page);
    void copy(const QString &text);
    void setStartAtLogin(bool on);

    QQmlApplicationEngine *m_engine;
    QString m_page;
    QString m_base;
    QString m_mock;
    QNetworkAccessManager *m_network;
    QSystemTrayIcon *m_icon;
    QMenu *m_menu;
    QPointer<QQuickWindow> m_window;
    // The menu lines whose words follow the service (liveTexts), in order.
    QList<QPointer<QAction>> m_live;
    QTimer m_poll;
    QTimer m_insightsPoll;
    QTimer m_waitForTray;

    // The last answers: /status?history=1 and /insights. `m_connected` is false once the service stops answering.
    QJsonObject m_status;
    QJsonObject m_insights;
    bool m_connected = false;
    // What the icon was last drawn with, so it is only sent again when it changes.
    QString m_drawn;
};
