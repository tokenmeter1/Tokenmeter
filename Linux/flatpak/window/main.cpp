// The Tokenmeter window, in the Flatpak and (when Linux/install.sh can compile it) in the per-user install.
// A QApplication (rather than a QGuiApplication) so that Plasma's style
// and colours reach the pages, as they do when Qt's `qml` tool opens them.
#include <QApplication>
#include <QDir>
#include <QFileInfo>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QUrl>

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
    // main.qml reads --page and --mock from the arguments, which it gets as they were given.
    engine.load(QUrl::fromLocalFile(page));
    return app.exec();
}
