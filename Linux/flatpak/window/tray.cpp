// Tokenmeter's icon in the notification area: `tokenmeter-window --tray`.
//
// The icon is the gauge, its needle following the tokens per second against the fastest in the last five minutes,
// as on the Mac's menu bar and in the Plasma widget. Hovering shows the speed; a left click opens the Tokenmeter
// window (in this process, so clicking again brings the same window back rather than opening another); the menu
// lists the servers with their speed, what Insights noticed, today's tokens, the pages, Copy API Address and
// Start at Login. It reads the tokenmeter service, like the window: http://127.0.0.1:7733, or $TOKENMETER_SERVICE.
#include "tray.h"
#include "onewindow.h"

#include <QAction>
#include <QActionGroup>
#include <QApplication>
#include <QClipboard>
#include <QDir>
#include <QEvent>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QDateTime>
#include <QMenu>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QPainter>
#include <QPainterPath>
#include <QPalette>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQuickWindow>
#include <QStandardPaths>
#include <QSystemTrayIcon>
#include <QtMath>

#include <algorithm>

namespace {

// The pages the menu opens, as the window's sidebar names them.
const QList<QPair<QString, QString>> pages = {
    {QStringLiteral("monitor"), QStringLiteral("Monitor")},
    {QStringLiteral("insights"), QStringLiteral("Insights")},
    {QStringLiteral("usage"), QStringLiteral("Usage")},
    {QStringLiteral("performance"), QStringLiteral("Performance")},
    {QStringLiteral("sessions"), QStringLiteral("Sessions")},
    {QStringLiteral("lab"), QStringLiteral("Tuning Lab")},
    {QStringLiteral("room"), QStringLiteral("Machine Room")},
    {QStringLiteral("gizmo"), QStringLiteral("Gizmo")},
    {QStringLiteral("engines"), QStringLiteral("Engines")},
    {QStringLiteral("agents"), QStringLiteral("Agents")},
    {QStringLiteral("settings"), QStringLiteral("Settings")},
};

QString speed(double tps) { return QString::number(tps, 'f', 1) + QStringLiteral(" tok/s"); }

// "1.2M", "34K", "980": as the pages write token counts.
QString compactTokens(double n)
{
    if (n >= 1e9) return QString::number(n / 1e9, 'f', 1) + QStringLiteral("B");
    if (n >= 1e6) return QString::number(n / 1e6, 'f', 1) + QStringLiteral("M");
    if (n >= 1e4) return QString::number(n / 1e3, 'f', 0) + QStringLiteral("K");
    return QString::number(qRound64(n));
}

// "Loading", "Offline": a server's state as the pages name it.
QString statusLabel(const QString &status)
{
    if (status.isEmpty()) return QStringLiteral("Unknown");
    return status.left(1).toUpper() + status.mid(1);
}

// "http://127.0.0.1:8080/v1": where clients send a server their requests.
QString apiURL(const QJsonObject &server)
{
    QString host = server.value(QStringLiteral("host")).toString(QStringLiteral("127.0.0.1"));
    if (host.isEmpty()) host = QStringLiteral("127.0.0.1");
    if (host.contains(QLatin1Char(':')) && !host.startsWith(QLatin1Char('[')))
        host = QLatin1Char('[') + host + QLatin1Char(']');
    return QStringLiteral("http://%1:%2/v1").arg(host).arg(server.value(QStringLiteral("port")).toInt());
}

// Keeps a menu line to `length` characters: long model names lose their middle, a long sentence its end.
QString shorten(const QString &text, int length, bool middle)
{
    if (text.size() <= length) return text;
    if (!middle) return text.left(length - 1).trimmed() + QStringLiteral("…");
    const int half = (length - 1) / 2;
    return text.left(half) + QStringLiteral("…") + text.right(length - 1 - half);
}

// Menu text shows "&" as a shortcut mark unless doubled.
QString plain(QString text) { return text.replace(QLatin1Char('&'), QStringLiteral("&&")); }

} // namespace

QIcon Tray::gauge(double level, bool active, bool alert, const QColor &ink)
{
    QIcon icon;
    for (int size : {16, 22, 24, 32, 44, 48, 64}) {
        QPixmap pixmap(size, size);
        pixmap.fill(Qt::transparent);
        QPainter painter(&pixmap);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.setOpacity(active ? 1.0 : 0.55);
        // Drawn as ui/Gauge.qml draws it: three quarters of a circle, open at the bottom, and a needle.
        const double s = size, cx = s / 2, cy = s / 2 + s * 0.08, radius = s * 0.42;
        const double stroke = qMax(1.5, s * 0.09);
        const double from = M_PI * 0.75, to = M_PI * 2.25;
        const double angle = from + (to - from) * qBound(0.0, level, 1.0);
        auto arc = [&](double start, double end) {
            QPainterPath path;
            const int steps = 48;
            for (int i = 0; i <= steps; i++) {
                const double a = start + (end - start) * i / steps;
                const QPointF point(cx + qCos(a) * radius, cy + qSin(a) * radius);
                if (i == 0) path.moveTo(point); else path.lineTo(point);
            }
            return path;
        };
        QColor faint = ink;
        faint.setAlphaF(0.35);
        painter.setPen(QPen(faint, stroke, Qt::SolidLine, Qt::RoundCap));
        painter.drawPath(arc(from, to));
        painter.setPen(QPen(ink, stroke, Qt::SolidLine, Qt::RoundCap));
        painter.drawPath(arc(from, qMax(from + 0.01, angle)));
        painter.setPen(QPen(ink, qMax(1.5, s * 0.08), Qt::SolidLine, Qt::RoundCap));
        painter.drawLine(QPointF(cx, cy), QPointF(cx + qCos(angle) * radius * 0.62, cy + qSin(angle) * radius * 0.62));
        painter.setPen(Qt::NoPen);
        painter.setBrush(ink);
        painter.drawEllipse(QPointF(cx, cy), stroke * 0.75, stroke * 0.75);
        // A high-priority finding: the state colours' amber, in the top right corner.
        // A gap is cut round it so it stays clear of the dial.
        if (alert) {
            painter.setOpacity(1.0);
            const double dot = qMax(2.5, s * 0.15), gap = qMax(1.0, s * 0.06);
            const QPointF centre(s - dot - 0.5, dot + 0.5);
            painter.setCompositionMode(QPainter::CompositionMode_Clear);
            painter.drawEllipse(centre, dot + gap, dot + gap);
            painter.setCompositionMode(QPainter::CompositionMode_SourceOver);
            painter.setBrush(QColor(QStringLiteral("#ffb45c")));
            painter.drawEllipse(centre, dot, dot);
        }
        painter.end();
        icon.addPixmap(pixmap);
    }
    return icon;
}

QString Tray::autostartFile()
{
    // Inside the Flatpak $XDG_CONFIG_HOME is the app's own folder; the session reads the one in the home folder.
    QString config = qEnvironmentVariable("XDG_CONFIG_HOME");
    if (config.isEmpty() || qEnvironmentVariableIsSet("FLATPAK_ID"))
        config = QDir::homePath() + QStringLiteral("/.config");
    return config + QStringLiteral("/autostart/tokenmeter-tray.desktop");
}

Tray::Tray(QQmlApplicationEngine *engine, const QString &page, QObject *parent)
    : QObject(parent), m_engine(engine), m_page(page), m_network(new QNetworkAccessManager(this)),
      m_icon(new QSystemTrayIcon(this)), m_menu(new QMenu())
{
    m_base = qEnvironmentVariable("TOKENMETER_SERVICE", QStringLiteral("http://127.0.0.1:7733"));
    // `--mock <folder>` reads the sample answers the pages are tried with (Linux/kde/mock), as the window does.
    const QStringList arguments = QCoreApplication::arguments();
    const int mock = arguments.indexOf(QStringLiteral("--mock"));
    if (mock >= 0 && mock + 1 < arguments.size()) m_mock = arguments.at(mock + 1);
    m_network->setTransferTimeout(1500);

    m_icon->setContextMenu(m_menu);
    connect(m_icon, &QSystemTrayIcon::activated, this, [this](QSystemTrayIcon::ActivationReason reason) {
        if (reason == QSystemTrayIcon::Trigger || reason == QSystemTrayIcon::DoubleClick) openWindow(QString());
        else if (reason == QSystemTrayIcon::MiddleClick) openWindow(QStringLiteral("insights"));
    });
    // The ink follows the desktop's colours, light or dark, when they change.
    qApp->installEventFilter(this);

    update();
    m_icon->show();

    m_poll.setInterval(2000);
    connect(&m_poll, &QTimer::timeout, this, &Tray::refresh);
    m_poll.start();
    m_insightsPoll.setInterval(30000);
    connect(&m_insightsPoll, &QTimer::timeout, this, &Tray::refreshInsights);
    m_insightsPoll.start();
    m_machinesPoll.setInterval(5000);
    connect(&m_machinesPoll, &QTimer::timeout, this, &Tray::refreshMachines);
    m_machinesPoll.start();
    refresh();
    refreshInsights();
    refreshMachines();
}

bool Tray::eventFilter(QObject *watched, QEvent *event)
{
    if (watched == qApp && event->type() == QEvent::ApplicationPaletteChange) update();
    return QObject::eventFilter(watched, event);
}

void Tray::read(const QString &path, std::function<void(const QJsonObject &)> done)
{
    if (!m_mock.isEmpty()) {
        // "/status?history=1" → status.json, "/insights" → insights.json.
        QFile file(m_mock + QLatin1Char('/') + path.mid(1).section(QLatin1Char('?'), 0, 0) + QStringLiteral(".json"));
        if (file.open(QIODevice::ReadOnly)) done(QJsonDocument::fromJson(file.readAll()).object());
        else done(QJsonObject());
        return;
    }
    QNetworkReply *reply = m_network->get(QNetworkRequest(QUrl(m_base + path)));
    connect(reply, &QNetworkReply::finished, this, [reply, done] {
        reply->deleteLater();
        if (reply->error() != QNetworkReply::NoError) { done(QJsonObject()); return; }
        done(QJsonDocument::fromJson(reply->readAll()).object());
    });
}

void Tray::refresh()
{
    // The icon is a gauge nobody stares at: it tells the service so ("watch=0"), which is then free to rest while no
    // server is up, and it asks less often itself until one is.
    read(QStringLiteral("/status?history=1&watch=0"), [this](const QJsonObject &answer) {
        m_connected = !answer.isEmpty();
        m_status = answer;
        bool online = false;
        for (const QJsonValue &server : answer.value(QStringLiteral("servers")).toArray())
            if (server.toObject().value(QStringLiteral("status")).toString() == QStringLiteral("online")) online = true;
        const int interval = online ? 2000 : 6000;
        if (m_poll.interval() != interval) m_poll.setInterval(interval);
        update();
    });
}

void Tray::refreshInsights()
{
    read(QStringLiteral("/insights"), [this](const QJsonObject &answer) {
        m_insights = answer;
        update();
    });
}

void Tray::refreshMachines()
{
    read(QStringLiteral("/machines"), [this](const QJsonObject &answer) {
        const QJsonArray machines = answer.value(QStringLiteral("machines")).toArray();
        if (machines == m_machines) return;
        m_machines = machines;
        update();
    });
}

QList<Tray::MeshServer> Tray::meshServers() const
{
    QList<MeshServer> list;
    const QString here = m_status.value(QStringLiteral("host")).toString(QStringLiteral("This computer"));
    for (const QJsonValue &value : m_status.value(QStringLiteral("servers")).toArray()) list.append({value.toObject(), here});
    if (!m_connected) return list;
    for (const QJsonValue &value : m_machines) {
        const QJsonObject machine = value.toObject();
        const QJsonObject report = machine.value(QStringLiteral("report")).toObject();
        if (machine.value(QStringLiteral("online")).toBool() != true || report.isEmpty()) continue;
        const QJsonArray cards = machine.value(QStringLiteral("cards")).toArray();
        const QString name = report.value(QStringLiteral("host")).toString(machine.value(QStringLiteral("address")).toString());
        for (const QJsonValue &server : report.value(QStringLiteral("servers")).toArray())
            if (cards.contains(server.toObject().value(QStringLiteral("id")))) list.append({server.toObject(), name});
    }
    return list;
}

int Tray::meshMachineCount() const
{
    int count = 1;
    if (!m_connected) return count;
    for (const QJsonValue &value : m_machines) {
        const QJsonObject machine = value.toObject();
        if (machine.value(QStringLiteral("online")).toBool() == true && !machine.value(QStringLiteral("report")).toObject().isEmpty()) count++;
    }
    return count;
}

QString Tray::meshTip(const QList<MeshServer> &servers, double total, int online) const
{
    const int machines = meshMachineCount();
    QStringList lines;
    lines << speed(total) + QStringLiteral(" · %1 of %2 %3").arg(online).arg(servers.size())
                 .arg(servers.size() == 1 ? QStringLiteral("server online") : QStringLiteral("servers online"))
                 + (machines > 1 ? QStringLiteral(" on %1 machines").arg(machines) : QString());
    // A line per model, the same model on several machines as one: its speed added up and where it runs.
    struct Row { QString model; double tps = 0; bool online = false; bool spoken = false; QStringList machines; QString status; };
    QList<Row> rows;
    for (const MeshServer &entry : servers) {
        const QString model = entry.server.value(QStringLiteral("model")).toString();
        const QString name = model.isEmpty() || model == QStringLiteral("No model loaded") ? QStringLiteral("No model") : model;
        auto it = std::find_if(rows.begin(), rows.end(), [&](const Row &r) { return r.model.compare(name, Qt::CaseInsensitive) == 0 && name != QStringLiteral("No model"); });
        if (it == rows.end()) { rows.append(Row{name}); it = rows.end() - 1; }
        const QString status = entry.server.value(QStringLiteral("status")).toString();
        if (status == QStringLiteral("online")) it->online = true;
        if (it->status.isEmpty() || status == QStringLiteral("online")) it->status = status;
        if (entry.server.contains(QStringLiteral("generationTPS"))) it->spoken = true;
        it->tps += entry.server.value(QStringLiteral("generationTPS")).toDouble();
        if (!it->machines.contains(entry.machine)) it->machines << entry.machine;
    }
    std::stable_sort(rows.begin(), rows.end(), [](const Row &a, const Row &b) {
        if (a.online != b.online) return a.online;
        return a.tps > b.tps;
    });
    for (const Row &row : rows) {
        const QString state = !row.online ? statusLabel(row.status) : row.spoken ? speed(row.tps) : QStringLiteral("Online");
        lines << shorten(row.model, 40, true) + QStringLiteral(" · ") + state
                     + (machines > 1 ? QStringLiteral(" · ") + row.machines.join(QStringLiteral(", ")) : QString());
    }
    // Today on every machine, each counting only its own requests.
    const QJsonObject today = m_status.value(QStringLiteral("today")).toObject();
    double tokens = today.value(QStringLiteral("prompt")).toDouble() + today.value(QStringLiteral("output")).toDouble();
    int requests = today.value(QStringLiteral("requests")).toInt();
    for (const QJsonValue &value : m_machines) {
        const QJsonObject machine = value.toObject();
        if (machine.value(QStringLiteral("online")).toBool() != true) continue;
        const QJsonObject t = machine.value(QStringLiteral("report")).toObject().value(QStringLiteral("today")).toObject();
        tokens += t.value(QStringLiteral("prompt")).toDouble() + t.value(QStringLiteral("output")).toDouble();
        requests += t.value(QStringLiteral("requests")).toInt();
    }
    lines << QStringLiteral("Today: %1 tokens in %2 requests").arg(compactTokens(tokens)).arg(requests);
    return lines.join(QLatin1Char('\n'));
}

void Tray::update()
{
    // The whole mesh, as the Plasma widget shows it: this machine's servers and the connected machines'.
    const QList<MeshServer> mesh = meshServers();
    double total = 0;
    int online = 0;
    for (const MeshServer &entry : mesh) {
        total += entry.server.value(QStringLiteral("generationTPS")).toDouble();
        if (entry.server.value(QStringLiteral("status")).toString() == QStringLiteral("online")) online++;
    }
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    while (!m_samples.isEmpty() && now - m_samples.first().first >= 300) m_samples.removeFirst();
    if (m_connected) m_samples.append({now, total});
    // The speed now against the fastest in the last five minutes (this machine's history and the mesh's samples),
    // as Backend.qml's `meshLevel`.
    double peak = 0;
    for (const auto &sample : m_samples) peak = qMax(peak, sample.second);
    for (const QJsonValue &sample : m_status.value(QStringLiteral("history")).toArray()) {
        double sum = 0;
        const QJsonObject throughput = sample.toObject().value(QStringLiteral("throughput")).toObject();
        for (auto it = throughput.begin(); it != throughput.end(); ++it) sum += it.value().toDouble();
        peak = qMax(peak, sum);
    }
    const double level = peak > 0 ? qMin(1.0, total / peak) : 0;
    bool alert = false;
    for (const QJsonValue &insight : m_insights.value(QStringLiteral("open")).toArray())
        if (insight.toObject().value(QStringLiteral("priority")).toInt() >= 2) alert = true;
    alert = alert && m_connected;

    // Redrawn when the needle moves by a step a 22 px icon can show, so the icon isn't resent every two seconds.
    const QColor ink = qApp->palette().color(QPalette::WindowText);
    const QString drawn = QStringLiteral("%1|%2|%3|%4").arg(qRound(level * 40)).arg(online > 0).arg(alert).arg(ink.name());
    if (drawn != m_drawn) {
        m_drawn = drawn;
        m_icon->setIcon(gauge(level, online > 0, alert, ink));
    }

    const QString headline = m_insights.value(QStringLiteral("headline")).toString();
    QString tip = !m_connected ? QStringLiteral("The Tokenmeter service isn't running")
                : mesh.isEmpty() ? QStringLiteral("No server running")
                : meshTip(mesh, total, online);
    if (m_connected && !headline.isEmpty()) tip += QLatin1Char('\n') + headline;
    m_icon->setToolTip(QStringLiteral("Tokenmeter\n") + tip);

    rebuildMenu();
}

QStringList Tray::liveTexts() const
{
    // In the menu's order: the header, a line per server, Insights' headline, today's tokens.
    QStringList texts;
    const QJsonArray servers = m_status.value(QStringLiteral("servers")).toArray();
    // The header adds up the mesh, as the tooltip does; the lines below are this machine's servers.
    const QList<MeshServer> mesh = meshServers();
    double meshTotal = 0;
    int meshOnline = 0;
    for (const MeshServer &entry : mesh) {
        meshTotal += entry.server.value(QStringLiteral("generationTPS")).toDouble();
        if (entry.server.value(QStringLiteral("status")).toString() == QStringLiteral("online")) meshOnline++;
    }
    const int machines = meshMachineCount();
    texts << (!m_connected ? QStringLiteral("The Tokenmeter service isn't running")
        : speed(meshTotal) + QStringLiteral(" · %1 of %2 %3").arg(meshOnline).arg(mesh.size())
              .arg(mesh.size() == 1 ? QStringLiteral("server online") : QStringLiteral("servers online"))
              + (machines > 1 ? QStringLiteral(" on %1 machines").arg(machines) : QString()));
    if (!m_connected) return texts;
    for (const QJsonValue &value : servers) {
        const QJsonObject s = value.toObject();
        const QString status = s.value(QStringLiteral("status")).toString();
        const QString model = shorten(s.value(QStringLiteral("model")).toString(QStringLiteral("No model")), 40, true);
        const QString state = status != QStringLiteral("online") ? statusLabel(status)
            : s.contains(QStringLiteral("generationTPS")) ? speed(s.value(QStringLiteral("generationTPS")).toDouble())
            : QStringLiteral("Online");
        texts << plain(QStringLiteral("%1 · %2 :%3 · %4").arg(model, s.value(QStringLiteral("engine")).toString())
                           .arg(s.value(QStringLiteral("port")).toInt()).arg(state));
    }
    const QString headline = m_insights.value(QStringLiteral("headline")).toString();
    if (!headline.isEmpty()) texts << plain(shorten(headline, 70, false));
    const QJsonObject today = m_status.value(QStringLiteral("today")).toObject();
    texts << QStringLiteral("Today: %1 tokens in %2 requests")
                 .arg(compactTokens(today.value(QStringLiteral("prompt")).toDouble() + today.value(QStringLiteral("output")).toDouble()))
                 .arg(today.value(QStringLiteral("requests")).toInt());
    return texts;
}

void Tray::rebuildMenu()
{
    const QJsonArray servers = m_status.value(QStringLiteral("servers")).toArray();
    const QString headline = m_insights.value(QStringLiteral("headline")).toString();
    const QStringList texts = liveTexts();

    // Rebuilt only when its lines come or go; otherwise their words change in place, so an open menu stays open
    // and follows the speed.
    QStringList lines{QString::number(m_connected), QString::number(!headline.isEmpty()), QString::number(startsAtLogin())};
    for (const QJsonValue &value : servers) {
        const QJsonObject s = value.toObject();
        lines << s.value(QStringLiteral("id")).toString() << s.value(QStringLiteral("model")).toString() << apiURL(s)
              << QString::number(s.value(QStringLiteral("status")).toString() == QStringLiteral("online"));
    }
    const QString shape = lines.join(QLatin1Char('\x1f'));
    if (m_menu->property("shape").toString() == shape && m_live.size() == texts.size()) {
        for (int i = 0; i < texts.size(); i++)
            if (m_live.at(i)) m_live.at(i)->setText(texts.at(i));
        return;
    }
    m_menu->setProperty("shape", shape);
    m_menu->clear();
    for (QObject *child : m_menu->findChildren<QMenu *>(QString(), Qt::FindDirectChildrenOnly)) child->deleteLater();
    m_live.clear();
    int next = 0;
    auto live = [&](QMenu *menu) {
        QAction *action = menu->addAction(texts.at(next++));
        m_live << action;
        return action;
    };

    live(m_menu)->setEnabled(false);
    if (!m_connected) {
        m_menu->addAction(QStringLiteral("Start it with: systemctl --user start tokenmeter"))->setEnabled(false);
    }

    // A line per server: its model, engine and port, and its speed; a click opens the Monitor.
    QMenu *copyMenu = nullptr;
    if (m_connected && !servers.isEmpty()) {
        m_menu->addSeparator();
        for (const QJsonValue &value : servers) {
            const QJsonObject s = value.toObject();
            const bool online = s.value(QStringLiteral("status")).toString() == QStringLiteral("online");
            QAction *row = live(m_menu);
            row->setIcon(QIcon::fromTheme(online ? QStringLiteral("media-record") : QStringLiteral("media-playback-stop")));
            connect(row, &QAction::triggered, this, [this] { openWindow(QStringLiteral("monitor")); });
            if (online) {
                if (!copyMenu) copyMenu = new QMenu(QStringLiteral("Copy API Address"), m_menu);
                const QString url = apiURL(s);
                const QString model = shorten(s.value(QStringLiteral("model")).toString(QStringLiteral("No model")), 40, true);
                connect(copyMenu->addAction(plain(model + QStringLiteral(" — ") + url)), &QAction::triggered, this, [this, url] { copy(url); });
            }
        }
    } else if (m_connected) {
        m_menu->addAction(QStringLiteral("No server running"))->setEnabled(false);
    }

    // What Insights noticed, in one line; a click opens Insights.
    if (m_connected && !headline.isEmpty()) {
        m_menu->addSeparator();
        QAction *insight = live(m_menu);
        insight->setIcon(QIcon::fromTheme(QStringLiteral("dialog-information")));
        connect(insight, &QAction::triggered, this, [this] { openWindow(QStringLiteral("insights")); });
    }
    // Today's tokens; a click opens Usage.
    if (m_connected) {
        m_menu->addSeparator();
        connect(live(m_menu), &QAction::triggered, this, [this] { openWindow(QStringLiteral("usage")); });
    }

    m_menu->addSeparator();
    QAction *open = m_menu->addAction(QIcon::fromTheme(QStringLiteral("tokenmeter")), QStringLiteral("Open Tokenmeter"));
    connect(open, &QAction::triggered, this, [this] { openWindow(QString()); });
    QMenu *pageMenu = m_menu->addMenu(QStringLiteral("Open Page"));
    for (const auto &page : pages) {
        const QString name = page.first;
        connect(pageMenu->addAction(page.second), &QAction::triggered, this, [this, name] { openWindow(name); });
    }
    if (copyMenu) m_menu->addMenu(copyMenu);

    m_menu->addSeparator();
    QAction *login = m_menu->addAction(QStringLiteral("Show Icon at Login"));
    login->setCheckable(true);
    login->setChecked(startsAtLogin());
    connect(login, &QAction::toggled, this, &Tray::setStartAtLogin);
    QAction *quit = m_menu->addAction(QIcon::fromTheme(QStringLiteral("application-exit")), QStringLiteral("Hide Icon"));
    connect(quit, &QAction::triggered, qApp, &QCoreApplication::quit);
}

void Tray::openWindow(const QString &page)
{
    if (m_window) {
        OneWindow::bringForward(m_window, page);
        return;
    }
    // A window opened from the menu, outside this process: that one comes forward instead of a second.
    if (m_mock.isEmpty() && OneWindow::askOpenWindow(page)) return;
    QQmlComponent component(m_engine, QUrl::fromLocalFile(m_page));
    QVariantMap initial;
    if (!page.isEmpty()) initial.insert(QStringLiteral("current"), page);
    QObject *object = component.createWithInitialProperties(initial);
    m_window = qobject_cast<QQuickWindow *>(object);
    if (!m_window) {
        qWarning("Tokenmeter: the window could not be opened: %s", qPrintable(component.errorString()));
        delete object;
        return;
    }
    // Closed, the window is let go, so the pages stop reading the service until it opens again.
    connect(m_window, &QWindow::visibleChanged, m_window, [window = m_window.data()](bool visible) {
        if (!visible) window->deleteLater();
    });
    // Another window asked for while this one is open (from the menu) brings this one forward.
    if (m_mock.isEmpty()) OneWindow::serve(m_window);
    m_window->requestActivate();
}

void Tray::copy(const QString &text)
{
    // On Wayland a program without a focused window can't always set the clipboard; wl-copy can.
    if (qEnvironmentVariableIsSet("WAYLAND_DISPLAY") && !QStandardPaths::findExecutable(QStringLiteral("wl-copy")).isEmpty()) {
        QProcess::startDetached(QStringLiteral("wl-copy"), {text});
        return;
    }
    QGuiApplication::clipboard()->setText(text);
}

bool Tray::startsAtLogin()
{
    // Turned off, the entry stays with Hidden=true (as the desktop's own autostart settings do), so that running
    // Linux/install.sh again doesn't turn it back on.
    QFile file(autostartFile());
    if (!file.open(QIODevice::ReadOnly)) return false;
    return !file.readAll().contains("\nHidden=true");
}

void Tray::setStartAtLogin(bool on)
{
    const QString path = autostartFile();
    QDir().mkpath(QFileInfo(path).absolutePath());
    // The same entry Linux/install.sh and the Flatpak's tokenmeter-app write.
    QString exec;
    if (qEnvironmentVariableIsSet("FLATPAK_ID")) {
        exec = QStringLiteral("flatpak run --command=tokenmeter-app ") + qEnvironmentVariable("FLATPAK_ID") + QStringLiteral(" --tray");
    } else {
        const QString launcher = QFileInfo(QCoreApplication::applicationFilePath()).absolutePath() + QStringLiteral("/tokenmeter-app");
        exec = QLatin1Char('"') + (QFileInfo::exists(launcher) ? launcher : QCoreApplication::applicationFilePath()) + QStringLiteral("\" --tray");
    }
    QFile file(path);
    if (file.open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        file.write(QStringLiteral("[Desktop Entry]\nType=Application\nName=Tokenmeter\n"
                                  "Comment=Tokenmeter's icon in the notification area\nExec=%1\nIcon=%2\n"
                                  "Terminal=false\nX-KDE-autostart-phase=2\n%3")
                       .arg(exec, QGuiApplication::desktopFileName(), on ? QString() : QStringLiteral("Hidden=true\n")).toUtf8());
    }
    // Rebuilt once the menu has finished with the action that called this.
    m_menu->setProperty("shape", QString());
    QTimer::singleShot(0, this, &Tray::rebuildMenu);
}
