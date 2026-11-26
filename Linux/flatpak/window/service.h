// Starting the tokenmeter service from the window, and reading why it stopped: the "service isn't running"
// screen (ui/ServiceStopped.qml) calls this as `serviceControl`. See service.cpp.
#pragma once

#include <QObject>
#include <QString>
#include <QStringList>

class ServiceControl : public QObject
{
    Q_OBJECT
    // How a start is done: "flatpak" (the Flatpak's own setup, outside the sandbox), "systemd" (the user unit),
    // "direct" (`tokenmeter serve` in the background, with its output in a log file), or "" when there is no
    // service to start.
    Q_PROPERTY(QString method READ method NOTIFY changed)
    // The command a person would type to start it, for Copy the Start Command.
    Q_PROPERTY(QString startCommand READ startCommand NOTIFY changed)
    // Whether it starts when the person logs in, and whether that can be changed from here.
    Q_PROPERTY(bool startsAtLogin READ startsAtLogin NOTIFY changed)
    Q_PROPERTY(bool canStartAtLogin READ canStartAtLogin NOTIFY changed)
    // True from start() until the command that starts it has finished.
    Q_PROPERTY(bool busy READ busy NOTIFY changed)
public:
    explicit ServiceControl(QObject *parent = nullptr);

    QString method() const { return m_method; }
    QString startCommand() const;
    bool startsAtLogin() const { return m_startsAtLogin; }
    bool canStartAtLogin() const { return m_method == QLatin1String("systemd") || m_method == QLatin1String("direct"); }
    bool busy() const { return m_busy; }

    // Starts the service, and has it start at login too or no longer. `finished` says how it went.
    Q_INVOKABLE void start(bool atLogin);
    // The last `lines` lines it wrote, oldest first, each "HH:MM:SS  text"; empty when it wrote nothing yet.
    Q_INVOKABLE QStringList recentLog(int lines) const;
    // The program that holds a port, "python3, process 48213", or "" when none can be named.
    Q_INVOKABLE QString portHolder(int port) const;
    // Reads again how the service is set up (after it was installed or removed while the window is open).
    Q_INVOKABLE void reload();
    // Closes this window and opens it again from the program and pages on disk now: after an update, so the window
    // is the installed version. The tray icon, a separate process, stays.
    Q_INVOKABLE void restartWindow();

signals:
    void changed();
    // `error` is empty when the start command succeeded (the service may still stop right after; its log says why).
    void finished(const QString &error);

private:
    QString m_method;
    QString m_binary;
    bool m_startsAtLogin = false;
    bool m_busy = false;
    bool m_flatpak = false;

    // Runs a command on the computer itself (outside the sandbox in the Flatpak) and waits up to `timeout` ms.
    QString run(const QStringList &command, int *status = nullptr, int timeout = 3000) const;
    QStringList onHost(const QStringList &command) const;
    bool systemd() const;
    QString logFile() const;
    QString autostartFile() const;
    void setDirectAtLogin(bool on);
};
