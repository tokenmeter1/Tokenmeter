#include "sharepicture.h"

#include <QClipboard>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QStandardPaths>
#include <QtEndian>

namespace {
QByteArray pngBytes(const QString &dataUrl)
{
    const int comma = dataUrl.indexOf(QLatin1Char(','));
    return QByteArray::fromBase64(dataUrl.mid(comma + 1).toLatin1());
}

quint32 crc32(const QByteArray &bytes)
{
    static quint32 table[256];
    static bool made = false;
    if (!made) {
        for (quint32 n = 0; n < 256; ++n) {
            quint32 c = n;
            for (int k = 0; k < 8; ++k) c = (c & 1) ? 0xedb88320u ^ (c >> 1) : c >> 1;
            table[n] = c;
        }
        made = true;
    }
    quint32 c = 0xffffffffu;
    for (const char b : bytes) c = table[(c ^ quint8(b)) & 0xff] ^ (c >> 8);
    return c ^ 0xffffffffu;
}

QByteArray bigEndian(quint32 value)
{
    QByteArray out(4, 0);
    qToBigEndian(value, out.data());
    return out;
}
} // namespace

QByteArray SharePicture::withText(const QByteArray &png, const QByteArray &keyword, const QByteArray &text)
{
    // The signature (8 bytes) and the header chunk (25) come first; the text goes right after them.
    if (png.size() < 33 || !png.startsWith("\x89PNG\r\n\x1a\n")) return png;
    const QByteArray data = keyword + '\0' + text;
    const QByteArray typed = QByteArray("tEXt") + data;
    const QByteArray chunk = bigEndian(quint32(data.size())) + typed + bigEndian(crc32(typed));
    return png.left(33) + chunk + png.mid(33);
}

QString SharePicture::save(const QString &dataUrl, const QString &card, const QString &name) const
{
    const QByteArray png = pngBytes(dataUrl);
    if (png.isEmpty()) return QString();
    // PNG text is Latin-1: anything past ASCII in the card goes as \uXXXX, which JSON reads back the same.
    QByteArray text;
    for (const QChar ch : card) {
        if (ch.unicode() < 0x80) text += char(ch.unicode());
        else text += QStringLiteral("\\u%1").arg(ch.unicode(), 4, 16, QLatin1Char('0')).toLatin1();
    }
    QString pictures = QStandardPaths::writableLocation(QStandardPaths::PicturesLocation);
    if (pictures.isEmpty()) pictures = QDir::homePath();
    // A folder of their own, which is all the Flatpak may write to.
    const QString folder = QDir(pictures).filePath(QStringLiteral("Tokenmeter"));
    QDir().mkpath(folder);
    const QFileInfo wanted(name);
    QString path = QDir(folder).filePath(name);
    for (int n = 2; QFileInfo::exists(path) && n < 1000; ++n)
        path = QDir(folder).filePath(QStringLiteral("%1-%2.%3").arg(wanted.completeBaseName()).arg(n).arg(wanted.suffix()));
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly)) return QString();
    const QByteArray bytes = withText(png, "tokenmeter-share", text);
    if (file.write(bytes) != bytes.size()) return QString();
    return path;
}

bool SharePicture::copy(const QString &dataUrl) const
{
    QImage image;
    if (!image.loadFromData(pngBytes(dataUrl), "PNG")) return false;
    QGuiApplication::clipboard()->setImage(image);
    return true;
}
