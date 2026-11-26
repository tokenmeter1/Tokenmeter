// Starting the tokenmeter service from the window, and reading why it stopped.
//
// The window only shows what the service reports, so when the service isn't running every page is empty. The
// "service isn't running" screen (ui/ServiceStopped.qml) offers to start it, and shows the end of its log so a
// person can see why it stopped (most often: another program holds its port). How it starts depends on how
// Tokenmeter was installed:
//
//   - the Flatpak: its own setup outside the sandbox (TOKENMETER_START_COMMAND, set by its tokenmeter-app), which
//     installs or starts the systemd user unit, or starts the service by itself where there is no systemd;
//   - Linux/install.sh with systemd: `systemctl --user start tokenmeter`, and `enable` for Start It When I Log In;
//   - without systemd: `tokenmeter serve` in the background, its output kept in ~/.local/state/tokenmeter/service.log,
//     and an autostart entry for Start It When I Log In.
#include "service.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QRegularExpression>
#include <QSet>
#include <QStandardPaths>
#include <QTimer>
#include <QVariantMap>

ServiceControl::ServiceControl(QObject *parent) : QObject(parent)
{
    m_flatpak = QFile::exists(QStringLiteral("/.flatpak-info"));
    reload();
}

QStringList ServiceControl::onHost(const QStringList &command) const
{
    if (!m_flatpak) return command;
    return QStringList{QStringLiteral("flatpak-spawn"), QStringLiteral("--host")} + command;
}

QString ServiceControl::run(const QStringList &command, int *status, int timeout) const
{
    QProcess process;
    process.setProcessChannelMode(QProcess::MergedChannels);
    process.start(command.first(), command.mid(1));
    if (!process.waitForStarted(timeout)) {
        if (status) *status = -1;
        return QString();
    }
    if (!process.waitForFinished(timeout)) {
        process.kill();
        process.waitForFinished(500);
        if (status) *status = -1;
        return QString::fromUtf8(process.readAll());
    }
    if (status) *status = process.exitStatus() == QProcess::NormalExit ? process.exitCode() : -1;
    return QString::fromUtf8(process.readAll());
}

bool ServiceControl::systemd() const
{
    if (!m_flatpak && QStandardPaths::findExecutable(QStringLiteral("systemctl")).isEmpty()) return false;
    int status = 0;
    run(onHost({QStringLiteral("systemctl"), QStringLiteral("--user"), QStringLiteral("cat"), QStringLiteral("tokenmeter.service")}), &status);
    return status == 0;
}

QString ServiceControl::logFile() const
{
    QString state = qEnvironmentVariable("XDG_STATE_HOME");
    if (state.isEmpty()) state = QDir::homePath() + QStringLiteral("/.local/state");
    return state + QStringLiteral("/tokenmeter/service.log");
}

QString ServiceControl::autostartFile() const
{
    QString config = qEnvironmentVariable("XDG_CONFIG_HOME");
    if (config.isEmpty()) config = QDir::homePath() + QStringLiteral("/.config");
    return config + QStringLiteral("/autostart/tokenmeter-service.desktop");
}

void ServiceControl::restartWindow()
{
    // The new window waits until this one is gone: while it is open, a second window only brings it forward
    // (onewindow.cpp). The arguments it was opened with, minus --page, which named the page it opened on.
    QStringList arguments = QCoreApplication::arguments().mid(1);
    const int page = arguments.indexOf(QStringLiteral("--page"));
    if (page >= 0) arguments.remove(page, qMin(2, int(arguments.size() - page)));
    const QString wait = QStringLiteral("while kill -0 %1 2>/dev/null; do sleep 0.2; done; exec \"$0\" \"$@\"")
                             .arg(QCoreApplication::applicationPid());
    QProcess::startDetached(QStringLiteral("/bin/sh"), QStringList{QStringLiteral("-c"), wait, QCoreApplication::applicationFilePath()} + arguments);
    QCoreApplication::quit();
}

void ServiceControl::reload()
{
    // The service next to this window (install.sh puts both in ~/.local/bin), else the first on the PATH.
    const QString beside = QCoreApplication::applicationDirPath() + QStringLiteral("/tokenmeter");
    m_binary = QFileInfo(beside).isExecutable() ? beside : QStandardPaths::findExecutable(QStringLiteral("tokenmeter"));

    const bool unit = systemd();
    if (m_flatpak && !qEnvironmentVariable("TOKENMETER_START_COMMAND").isEmpty()) m_method = QStringLiteral("flatpak");
    else if (unit) m_method = QStringLiteral("systemd");
    else if (!m_binary.isEmpty()) m_method = QStringLiteral("direct");
    else m_method = QString();

    if (unit) {
        int status = 0;
        run(onHost({QStringLiteral("systemctl"), QStringLiteral("--user"), QStringLiteral("is-enabled"), QStringLiteral("--quiet"), QStringLiteral("tokenmeter.service")}), &status);
        m_startsAtLogin = status == 0;
    } else {
        QFile file(autostartFile());
        m_startsAtLogin = file.open(QIODevice::ReadOnly) && !QString::fromUtf8(file.readAll()).contains(QStringLiteral("Hidden=true"));
    }
    emit changed();
}

QString ServiceControl::startCommand() const
{
    if (m_method == QLatin1String("systemd") || m_method == QLatin1String("flatpak")) return QStringLiteral("systemctl --user start tokenmeter");
    return QStringLiteral("tokenmeter serve");
}

void ServiceControl::setDirectAtLogin(bool on)
{
    const QString path = autostartFile();
    if (!on) {
        QFile::remove(path);
        return;
    }
    QDir().mkpath(QFileInfo(path).absolutePath());
    QDir().mkpath(QFileInfo(logFile()).absolutePath());
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Truncate)) return;
    const QString command = QStringLiteral("sh -c 'exec \"%1\" serve >> \"%2\" 2>&1'").arg(m_binary, logFile());
    file.write(QStringLiteral("[Desktop Entry]\nType=Application\nName=Tokenmeter Service\n"
                              "Comment=Watches the local inference servers for Tokenmeter\nExec=%1\nTerminal=false\n"
                              "NoDisplay=true\nX-KDE-autostart-phase=1\n").arg(command).toUtf8());
}

void ServiceControl::start(bool atLogin)
{
    if (m_busy) return;
    if (m_method.isEmpty()) {
        emit finished(QStringLiteral("No tokenmeter service was found on this computer. Install Tokenmeter again (Linux/install.sh), which puts it in ~/.local/bin."));
        return;
    }
    m_busy = true;
    emit changed();

    QStringList command;
    if (m_method == QLatin1String("flatpak")) {
        command = {QStringLiteral("sh"), QStringLiteral("-c"), qEnvironmentVariable("TOKENMETER_START_COMMAND")};
    } else if (m_method == QLatin1String("systemd")) {
        // `reset-failed` first: a unit that kept failing is otherwise refused for a while ("start request repeated
        // too quickly").
        const QString login = atLogin ? QStringLiteral("enable") : QStringLiteral("disable");
        command = {QStringLiteral("sh"), QStringLiteral("-c"),
                   QStringLiteral("systemctl --user reset-failed tokenmeter.service 2>/dev/null; systemctl --user %1 tokenmeter.service 2>&1; "
                                  "systemctl --user start tokenmeter.service").arg(login)};
        command = onHost(command);
    } else {
        setDirectAtLogin(atLogin);
        QDir().mkpath(QFileInfo(logFile()).absolutePath());
        // Its own session, so it keeps running when this window closes; its output goes to the log, so that
        // nothing it prints is lost and printing never fails.
        const qint64 started = QDateTime::currentSecsSinceEpoch();
        QFile log(logFile());
        if (log.open(QIODevice::Append)) {
            log.write(QStringLiteral("--- Started from the Tokenmeter window at %1\n")
                          .arg(QDateTime::fromSecsSinceEpoch(started).toString(QStringLiteral("yyyy-MM-dd HH:mm:ss"))).toUtf8());
            log.close();
        }
        const bool ok = QProcess::startDetached(QStringLiteral("setsid"),
            {QStringLiteral("sh"), QStringLiteral("-c"), QStringLiteral("exec \"$0\" serve >> \"$1\" 2>&1 < /dev/null"), m_binary, logFile()});
        m_busy = false;
        m_startsAtLogin = atLogin;
        emit changed();
        emit finished(ok ? QString() : QStringLiteral("%1 could not be started.").arg(m_binary));
        return;
    }

    auto *process = new QProcess(this);
    process->setProcessChannelMode(QProcess::MergedChannels);
    connect(process, &QProcess::finished, this, [this, process, atLogin](int code, QProcess::ExitStatus status) {
        const QString output = QString::fromUtf8(process->readAll()).trimmed();
        process->deleteLater();
        m_busy = false;
        if (m_method == QLatin1String("systemd")) m_startsAtLogin = atLogin;
        emit changed();
        if (status == QProcess::NormalExit && code == 0) emit finished(QString());
        else emit finished(output.isEmpty() ? QStringLiteral("Starting it failed.") : output.split(QLatin1Char('\n')).last());
    });
    connect(process, &QProcess::errorOccurred, this, [this, process](QProcess::ProcessError error) {
        if (error != QProcess::FailedToStart) return;
        process->deleteLater();
        m_busy = false;
        emit changed();
        emit finished(QStringLiteral("%1 could not be run.").arg(process->program()));
    });
    process->start(command.first(), command.mid(1));
}

QStringList ServiceControl::recentLog(int lines) const
{
    QStringList out;
    const int count = qBound(1, lines, 200);
    if (m_method == QLatin1String("systemd") || (m_method == QLatin1String("flatpak") && systemd())) {
        // "1763710001.123456 host tokenmeter[123]: text"; systemd's own lines about the unit come too.
        const QString text = run(onHost({QStringLiteral("journalctl"), QStringLiteral("--user"), QStringLiteral("-u"), QStringLiteral("tokenmeter.service"),
                                         QStringLiteral("-n"), QString::number(count), QStringLiteral("--no-pager"), QStringLiteral("-o"), QStringLiteral("short-unix")}));
        static const QRegularExpression line(QStringLiteral("^(\\d+)(?:\\.\\d+)?\\s+\\S+\\s+[^:]+:\\s?(.*)$"));
        for (const QString &raw : text.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
            const QRegularExpressionMatch match = line.match(raw);
            if (!match.hasMatch()) continue;
            const QDateTime time = QDateTime::fromSecsSinceEpoch(match.captured(1).toLongLong());
            out << time.toString(QStringLiteral("HH:mm:ss")) + QStringLiteral("  ") + match.captured(2);
        }
        return out;
    }
    QString text;
    QString when;
    if (m_flatpak) {
        text = run(onHost({QStringLiteral("sh"), QStringLiteral("-c"),
                           QStringLiteral("tail -n %1 \"${XDG_DATA_HOME:-$HOME/.local/share}/tokenmeter-flatpak/service.log\" 2>/dev/null").arg(count)}));
    } else {
        QFile file(logFile());
        if (file.open(QIODevice::ReadOnly)) {
            // The end of the file is enough; it grows by a few lines a day.
            if (file.size() > 64 * 1024) file.seek(file.size() - 64 * 1024);
            text = QString::fromUtf8(file.readAll());
            when = QFileInfo(file).lastModified().toString(QStringLiteral("HH:mm:ss"));
        }
    }
    QStringList all = text.split(QLatin1Char('\n'), Qt::SkipEmptyParts);
    if (all.size() > count) all = all.mid(all.size() - count);
    // A plain log has no times: each line gets the time the file was last written, the last line's at least.
    for (int i = 0; i < all.size(); i++) out << (i == all.size() - 1 && !when.isEmpty() ? when : QStringLiteral("        ")) + QStringLiteral("  ") + all.at(i);
    return out;
}

// Without `ss`: the listening socket's inode from /proc/net/tcp(6), then the process that has it open. Only this
// user's processes can be looked into, which is enough: the service only ever stops for its own user's programs.
static QString procHolder(int port)
{
    QSet<QString> inodes;
    for (const QString &table : {QStringLiteral("/proc/net/tcp"), QStringLiteral("/proc/net/tcp6")}) {
        QFile file(table);
        if (!file.open(QIODevice::ReadOnly)) continue;
        const QStringList lines = QString::fromLatin1(file.readAll()).split(QLatin1Char('\n'), Qt::SkipEmptyParts);
        for (int i = 1; i < lines.size(); i++) {
            // sl local_address rem_address st … uid timeout inode
            const QStringList fields = lines.at(i).simplified().split(QLatin1Char(' '));
            if (fields.size() < 10 || fields.at(3) != QLatin1String("0A")) continue;
            bool ok = false;
            if (fields.at(1).section(QLatin1Char(':'), -1).toInt(&ok, 16) == port && ok) inodes.insert(fields.at(9));
        }
    }
    if (inodes.isEmpty()) return QString();
    const QStringList pids = QDir(QStringLiteral("/proc")).entryList(QDir::Dirs | QDir::NoDotAndDotDot);
    for (const QString &pid : pids) {
        if (pid.toInt() <= 0) continue;
        const QDir fds(QStringLiteral("/proc/%1/fd").arg(pid));
        for (const QFileInfo &fd : fds.entryInfoList(QDir::Files | QDir::System | QDir::NoDotAndDotDot)) {
            const QString target = fd.symLinkTarget().section(QLatin1Char('/'), -1);
            if (!target.startsWith(QLatin1String("socket:["))) continue;
            if (!inodes.contains(target.mid(8, target.size() - 9))) continue;
            QFile comm(QStringLiteral("/proc/%1/comm").arg(pid));
            const QString name = comm.open(QIODevice::ReadOnly) ? QString::fromUtf8(comm.readAll()).trimmed() : QStringLiteral("a program");
            return QStringLiteral("%1, process %2").arg(name, pid);
        }
    }
    return QStringLiteral("a program of another user");
}

QString ServiceControl::portHolder(int port) const
{
    if (port <= 0 || port > 65535) return QString();
    if (!m_flatpak) {
        const QString local = procHolder(port);
        if (!local.isEmpty()) return local;
    }
    // LISTEN 0 4096 127.0.0.1:7733 0.0.0.0:* users:(("python3",pid=48213,fd=3))
    const QString text = run(onHost({QStringLiteral("ss"), QStringLiteral("-H"), QStringLiteral("-ltnp"), QStringLiteral("sport = :%1").arg(port)}));
    static const QRegularExpression user(QStringLiteral("users:\\(\\(\"([^\"]+)\",pid=(\\d+)"));
    const QRegularExpressionMatch match = user.match(text);
    if (match.hasMatch()) return QStringLiteral("%1, process %2").arg(match.captured(1), match.captured(2));
    // Held by another user's program, whose name ss may not tell: that it is held is still worth saying.
    return text.contains(QStringLiteral(":%1").arg(port)) ? QStringLiteral("a program of another user") : QString();
}
