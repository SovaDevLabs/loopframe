#include "../native/player/previewcodec.h"

#include <iostream>

int main() {
    PreviewCodec codec;
    if (!codec.frame(0).isNull()) return 1;
    codec.append({});
    if (codec.count() != 0) return 2;

    QVector<QImage> expected;
    QImage image(159, 241, QImage::Format_RGB16);
    image.fill(Qt::black);
    for (int i = 0; i < 13; ++i) {
        if (i == 9) image.fill(Qt::red);
        if (i > 1) {
            // Include the final partial tile and frames with multiple changes.
            image.setPixelColor(image.width() - 1, image.height() - i, Qt::white);
            image.setPixelColor(2 * i, i + 1, Qt::green);
        }
        expected.append(image);
        codec.append(image);
    }
    if (codec.bytes() >= image.sizeInBytes() * expected.size()) return 3;
    QImage landscape(311, 100, QImage::Format_RGB32);
    landscape.fill(Qt::blue);
    expected.append(landscape.convertToFormat(QImage::Format_RGB16));
    codec.append(landscape);
    if (codec.count() != expected.size() || !codec.frame(-1).isNull()
        || !codec.frame(codec.count()).isNull()) return 4;

    for (int i = expected.size() - 1; i >= 0; --i) {
        QImage decoded = codec.frame(i);
        if (decoded != expected.at(i)) {
            std::cerr << "Round-trip mismatch at frame " << i << '\n';
            return 5;
        }
        decoded.fill(Qt::yellow);
        if (codec.frame(i) != expected.at(i)) return 6;
    }
    std::cout << "RGB565 key and tile-delta frames round-tripped in reverse order.\n";
}
