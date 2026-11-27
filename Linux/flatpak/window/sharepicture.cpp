#include "sharepicture.h"

#include <QClipboard>
#include <QDir>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QUrl>
#include <QGuiApplication>
#include <QImage>
#include <QStandardPaths>
#include <QtEndian>

#include <algorithm>
#include <array>
#include <cmath>
#include <vector>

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
QString picturesFile(const QString &name)
{
    QString pictures = QStandardPaths::writableLocation(QStandardPaths::PicturesLocation);
    if (pictures.isEmpty()) pictures = QDir::homePath();
    // A folder of their own, which is all the Flatpak may write to.
    const QString folder = QDir(pictures).filePath(QStringLiteral("Tokenmeter"));
    QDir().mkpath(folder);
    const QFileInfo wanted(name);
    QString path = QDir(folder).filePath(name);
    for (int n = 2; QFileInfo::exists(path) && n < 1000; ++n)
        path = QDir(folder).filePath(QStringLiteral("%1-%2.%3").arg(wanted.completeBaseName()).arg(n).arg(wanted.suffix()));
    return path;
}

// The GIF's pieces, as ui/ShareLoop.js writes them.
int key15(QRgb c) { return ((qRed(c) >> 3) << 10) | ((qGreen(c) >> 3) << 5) | (qBlue(c) >> 3); }
int channel(int key, int c) { return c == 0 ? key >> 10 : c == 1 ? (key >> 5) & 31 : key & 31; }

struct Palette {
    std::vector<std::array<int, 3>> colours;
    std::vector<int> lookup = std::vector<int>(32768, -1);

    int index(int key)
    {
        if (lookup[key] >= 0) return lookup[key];
        const int r = (key >> 10) * 8 + 4, g = ((key >> 5) & 31) * 8 + 4, b = (key & 31) * 8 + 4;
        int nearest = 0, distance = 1 << 30;
        for (int j = 0; j < int(colours.size()); ++j) {
            const int dr = colours[j][0] - r, dg = colours[j][1] - g, db = colours[j][2] - b;
            const int d = dr * dr * 2 + dg * dg * 4 + db * db * 3;
            if (d < distance) { distance = d; nearest = j; }
        }
        return lookup[key] = nearest;
    }
};

// At most 255 colours, by median cut over a 15-bit histogram of the samples; index 255 is "unchanged".
Palette palette(const QList<QImage> &samples)
{
    std::vector<quint32> counts(32768, 0);
    for (const QImage &image : samples) {
        for (int y = 0; y < image.height(); ++y) {
            const QRgb *row = reinterpret_cast<const QRgb *>(image.constScanLine(y));
            for (int x = 0; x < image.width(); x += 2) counts[key15(row[x])]++;
        }
    }
    std::vector<std::vector<int>> boxes(1);
    for (int key = 0; key < 32768; ++key) if (counts[key]) boxes[0].push_back(key);
    while (boxes.size() < 255) {
        int best = -1, bestChannel = 0;
        double bestScore = 0;
        for (int b = 0; b < int(boxes.size()); ++b) {
            const auto &box = boxes[b];
            if (box.size() < 2) continue;
            double weight = 0;
            int low[3] = {31, 31, 31}, high[3] = {0, 0, 0};
            for (int key : box) {
                weight += counts[key];
                for (int c = 0; c < 3; ++c) {
                    low[c] = std::min(low[c], channel(key, c));
                    high[c] = std::max(high[c], channel(key, c));
                }
            }
            int widest = 0;
            for (int c = 1; c < 3; ++c) if (high[c] - low[c] > high[widest] - low[widest]) widest = c;
            const int spread = high[widest] - low[widest];
            if (spread == 0) continue;
            const double score = double(spread) * spread * std::sqrt(weight);
            if (score > bestScore) { bestScore = score; best = b; bestChannel = widest; }
        }
        if (best < 0) break;
        std::vector<int> split = boxes[best];
        std::stable_sort(split.begin(), split.end(), [&](int a, int b) { return channel(a, bestChannel) < channel(b, bestChannel); });
        double total = 0, half = 0;
        for (int key : split) total += counts[key];
        size_t cut = 1;
        for (size_t i = 0; i + 1 < split.size(); ++i) {
            half += counts[split[i]];
            if (half * 2 >= total) { cut = i + 1; break; }
        }
        boxes[best] = std::vector<int>(split.begin(), split.begin() + cut);
        boxes.insert(boxes.begin() + best + 1, std::vector<int>(split.begin() + cut, split.end()));
    }
    Palette out;
    for (const auto &box : boxes) {
        double sum[3] = {0, 0, 0}, n = 0;
        for (int k : box) {
            const double w = counts[k];
            sum[0] += ((k >> 10) * 8 + 4) * w;
            sum[1] += (((k >> 5) & 31) * 8 + 4) * w;
            sum[2] += ((k & 31) * 8 + 4) * w;
            n += w;
        }
        if (n > 0) out.colours.push_back({int(std::lround(sum[0] / n)), int(std::lround(sum[1] / n)), int(std::lround(sum[2] / n))});
    }
    if (out.colours.empty()) out.colours.push_back({0, 0, 0});
    return out;
}

void word(QByteArray &out, int value)
{
    out.append(char(value & 255));
    out.append(char((value >> 8) & 255));
}

// GIF's LZW for 8-bit indices, in sub-blocks of at most 255 bytes.
void lzw(QByteArray &out, const std::vector<quint8> &pixels)
{
    int size = 9, next = 258, generation = 1;
    std::vector<int> stamp(4096 * 256, 0);
    std::vector<qint16> codes(4096 * 256, 0);
    QByteArray block;
    quint32 held = 0;
    int bits = 0;
    auto put = [&](int code) {
        held |= quint32(code) << bits;
        bits += size;
        while (bits >= 8) {
            block.append(char(held & 255));
            held >>= 8;
            bits -= 8;
            if (block.size() == 255) { out.append(char(255)); out.append(block); block.clear(); }
        }
    };
    out.append(char(8));
    put(256);
    int prefix = pixels[0];
    for (size_t p = 1; p < pixels.size(); ++p) {
        const int k = pixels[p], slot = prefix * 256 + k;
        if (stamp[slot] == generation) { prefix = codes[slot]; continue; }
        put(prefix);
        if (next < 4096) {
            stamp[slot] = generation;
            codes[slot] = qint16(next);
            if (next == (1 << size) && size < 12) ++size;
            ++next;
        } else {
            put(256);
            ++generation;
            size = 9;
            next = 258;
        }
        prefix = k;
    }
    put(prefix);
    put(257);
    if (bits > 0) block.append(char(held & 255));
    if (!block.isEmpty()) { out.append(char(block.size())); out.append(block); }
    out.append(char(0));
}
} // namespace

QByteArray SharePicture::gif(const QList<QImage> &frames, int delay)
{
    if (frames.isEmpty()) return QByteArray();
    QList<QImage> images;
    for (const QImage &frame : frames) images.append(frame.convertToFormat(QImage::Format_RGB32));
    const int width = images[0].width(), height = images[0].height();
    Palette colours = palette({images[0], images[images.size() / 2]});
    QByteArray out("GIF89a");
    word(out, width);
    word(out, height);
    out.append(char(0xF7)); out.append(char(0)); out.append(char(0));
    for (int c = 0; c < 256; ++c) {
        const std::array<int, 3> colour = c < int(colours.colours.size()) ? colours.colours[c] : std::array<int, 3>{0, 0, 0};
        for (int v : colour) out.append(char(v));
    }
    // Plays forever.
    out.append("\x21\xFF\x0BNETSCAPE2.0\x03\x01", 16);
    word(out, 0);
    out.append(char(0));
    std::vector<quint8> before;
    for (const QImage &image : images) {
        if (image.width() != width || image.height() != height) continue;
        std::vector<quint8> indices(size_t(width) * height);
        for (int y = 0; y < height; ++y) {
            const QRgb *row = reinterpret_cast<const QRgb *>(image.constScanLine(y));
            for (int x = 0; x < width; ++x) indices[size_t(y) * width + x] = quint8(colours.index(key15(row[x])));
        }
        int left = 0, top = 0, right = width - 1, bottom = height - 1;
        std::vector<quint8> pixels;
        if (before.empty()) {
            pixels = indices;
        } else {
            left = width; top = height; right = -1; bottom = -1;
            for (int y = 0; y < height; ++y) {
                for (int x = 0; x < width; ++x) {
                    const size_t at = size_t(y) * width + x;
                    if (indices[at] != before[at]) {
                        left = std::min(left, x); right = std::max(right, x);
                        top = std::min(top, y); bottom = y;
                    }
                }
            }
            if (right < 0) { left = 0; top = 0; right = 0; bottom = 0; }
            const int w = right - left + 1, h = bottom - top + 1;
            pixels.resize(size_t(w) * h);
            for (int y = 0; y < h; ++y) {
                for (int x = 0; x < w; ++x) {
                    const size_t at = size_t(top + y) * width + left + x;
                    pixels[size_t(y) * w + x] = indices[at] == before[at] ? 255 : indices[at];
                }
            }
        }
        out.append(char(0x21)); out.append(char(0xF9)); out.append(char(4)); out.append(char(before.empty() ? 0x04 : 0x05));
        word(out, delay);
        out.append(char(255)); out.append(char(0));
        out.append(char(0x2C));
        word(out, left); word(out, top); word(out, right - left + 1); word(out, bottom - top + 1);
        out.append(char(0));
        lzw(out, pixels);
        before = indices;
    }
    out.append(char(0x3B));
    return out;
}

void SharePicture::loopFrame(const QString &dataUrl)
{
    QImage image;
    if (image.loadFromData(pngBytes(dataUrl), "PNG")) m_frames.append(image);
}

QString SharePicture::saveLoop(const QString &name, int delay)
{
    const QByteArray bytes = gif(m_frames, delay);
    m_frames.clear();
    if (bytes.isEmpty()) return QString();
    const QString path = picturesFile(name);
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size()) return QString();
    return path;
}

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
    // (As a uint: Qt 6.9 and later read a char16_t given to arg() as a character, and this call then doesn't compile.)
    QByteArray text;
    for (const QChar ch : card) {
        if (ch.unicode() < 0x80) text += char(ch.unicode());
        else text += QStringLiteral("\\u%1").arg(uint(ch.unicode()), 4, 16, QLatin1Char('0')).toLatin1();
    }
    const QString path = picturesFile(name);
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly)) return QString();
    const QByteArray bytes = withText(png, "tokenmeter-share", text);
    if (file.write(bytes) != bytes.size()) return QString();
    return path;
}

QString SharePicture::saveText(const QString &text, const QString &name) const
{
    const QString path = picturesFile(name);
    QFile file(path);
    const QByteArray bytes = text.toUtf8();
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size()) return QString();
    return path;
}

bool SharePicture::copy(const QString &dataUrl) const
{
    QImage image;
    if (!image.loadFromData(pngBytes(dataUrl), "PNG")) return false;
    QGuiApplication::clipboard()->setImage(image);
    return true;
}

QString SharePicture::readCard(const QString &url) const
{
    const QUrl asked(url);
    QFile file(asked.isLocalFile() ? asked.toLocalFile() : url);
    if (!file.open(QIODevice::ReadOnly)) return QString();
    return QString::fromLatin1(file.read(cardHead).toBase64());
}

QString SharePicture::pickCard() const
{
    const QString pictures = QStandardPaths::writableLocation(QStandardPaths::PicturesLocation);
    const QString path = QFileDialog::getOpenFileName(nullptr, QStringLiteral("Compare With a Card"), pictures,
                                                      QStringLiteral("Tokenmeter cards (*.png *.html *.htm)"));
    return path.isEmpty() ? QString() : readCard(path);
}

QString SharePicture::savePage(const QString &html, const QString &name) const
{
    if (html.isEmpty()) return QString();
    const QString path = picturesFile(name);
    QFile file(path);
    const QByteArray bytes = html.toUtf8();
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size()) return QString();
    return path;
}
