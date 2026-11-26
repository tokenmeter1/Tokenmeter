// The Tokenmeter window, in the Flatpak and (when Linux/install.sh can compile it) in the per-user install.
// With --tray it is Tokenmeter's icon in the notification area instead (tray.cpp), which opens the window on a click.
// A QApplication (rather than a QGuiApplication) so that Plasma's style
// and colours reach the pages, as they do when Qt's `qml` tool opens them.
#include <QApplication>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDir>
#include <QFileInfo>
#include <QIcon>
#include <QLockFile>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QStandardPaths>
#include <QTimer>
#include <QUrl>
#include <QWindow>

#include "onewindow.h"
#include "service.h"
#include "sharepicture.h"
#include "tray.h"

int main(int argc, char *argv[])
{
    // Every page wears the Machine Room's colours: main.qml sets them as the window's palette and the controls are
    // RoomStyle's (ui/RoomStyle, Fusion underneath), not Plasma's, which would draw them in the desktop's theme.
    qputenv("QT_QUICK_CONTROLS_STYLE", "RoomStyle");
    QApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("Tokenmeter"));
    app.setOrganizationName(QStringLiteral("Tokenmeter"));
    // Names the window after the menu entry (TOKENMETER_ID.desktop), so Plasma shows its icon in the task bar.
    // Qt's `qml` tool can't: it calls every window it opens "org.qt-project.qml".
    app.setDesktopFileName(QStringLiteral(TOKENMETER_ID));
    app.setWindowIcon(QIcon::fromTheme(QStringLiteral(TOKENMETER_ID)));

    // TOKENMETER_QML opens other pages, such as a checkout's Linux/kde/app/main.qml while working on them.
    const QString page = qEnvironmentVariableIsSet("TOKENMETER_QML") ? qEnvironmentVariable("TOKENMETER_QML")
                                                                    : QStringLiteral(TOKENMETER_QML);
    QQmlApplicationEngine engine;
    // RoomStyle lives in the pages' ui folder, next to app/.
    engine.addImportPath(QDir::cleanPath(QFileInfo(page).absolutePath() + QStringLiteral("/../ui")));
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app,
                     [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);

    if (app.arguments().contains(QStringLiteral("--tray"))) {
        // The icon stays when its window closes, and there is only ever one.
        app.setQuitOnLastWindowClosed(false);
        QString runtime = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
        if (runtime.isEmpty()) runtime = QDir::tempPath();
        QLockFile lock(runtime + QStringLiteral("/tokenmeter-tray.lock"));
        if (!lock.tryLock(0)) return 0;
        // Started at login, the icon can come before the panel that shows it. Qt picks how to show an icon when
        // the first one is made, so it waits (up to two minutes) for the notification area to be there.
        int waited = 0;
        QTimer wait;
        auto ready = [] {
            QDBusConnectionInterface *bus = QDBusConnection::sessionBus().interface();
            return bus && bus->isServiceRegistered(QStringLiteral("org.kde.StatusNotifierWatcher")).value();
        };
        QObject::connect(&wait, &QTimer::timeout, &app, [&] {
            if (!ready() && ++waited < 60) return;
            wait.stop();
            new Tray(&engine, page, &app);
        });
        wait.start(2000);
        if (ready()) { wait.stop(); new Tray(&engine, page, &app); }
        return app.exec();
    }

    // A window is already open (from the menu, or from the notification area icon): that one comes forward instead.
    const QStringList arguments = app.arguments();
    const int pageArgument = arguments.indexOf(QStringLiteral("--page"));
    if (!arguments.contains(QStringLiteral("--mock"))
        && OneWindow::askOpenWindow(pageArgument >= 0 && pageArgument + 1 < arguments.size() ? arguments.at(pageArgument + 1) : QString()))
        return 0;

    // The "service isn't running" screen starts the service and reads its log through this.
    ServiceControl service;
    engine.rootContext()->setContextProperty(QStringLiteral("serviceControl"), &service);
    // The Share sheet saves and copies its picture through this.
    SharePicture sharePicture;
    engine.rootContext()->setContextProperty(QStringLiteral("sharePicture"), &sharePicture);

    // main.qml reads --page and --mock from the arguments, which it gets as they were given.
    engine.load(QUrl::fromLocalFile(page));
    if (!engine.rootObjects().isEmpty() && !arguments.contains(QStringLiteral("--mock")))
        OneWindow::serve(qobject_cast<QWindow *>(engine.rootObjects().constFirst()));
    return app.exec();
}
