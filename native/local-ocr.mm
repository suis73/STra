#import <Foundation/Foundation.h>

#include <onnxruntime_cxx_api.h>
#include <opencv2/imgproc.hpp>
#include <tesseract/baseapi.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

namespace {
using Quad = std::array<cv::Point2f, 4>;

struct Model {
    Ort::Session session;
    std::string inputName;
    std::string outputName;

    Model(Ort::Env& environment, NSString *path, const Ort::SessionOptions& options)
        : session(environment, path.fileSystemRepresentation, options) {
        Ort::AllocatorWithDefaultOptions allocator;
        inputName = session.GetInputNameAllocated(0, allocator).get();
        outputName = session.GetOutputNameAllocated(0, allocator).get();
    }

    Ort::Value predict(cv::Mat image) {
        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        std::array<int64_t, 4> shape{1, 3, image.rows, image.cols};
        std::vector<float> data(image.total() * 3);
        std::vector<cv::Mat> channels;
        for (int index = 0; index < 3; ++index) {
            channels.emplace_back(image.rows, image.cols, CV_32F, data.data() + index * image.total());
        }
        cv::split(image, channels);
        auto tensor = Ort::Value::CreateTensor<float>(memory, data.data(), data.size(), shape.data(), shape.size());
        const char *input = inputName.c_str();
        const char *output = outputName.c_str();
        return std::move(session.Run(Ort::RunOptions{nullptr}, &input, &tensor, 1, &output, 1).front());
    }
};

struct Engine {
    Ort::Env environment{ORT_LOGGING_LEVEL_ERROR, "STra"};
    std::unique_ptr<Model> detector;
    std::unique_ptr<Model> recognizer;
    tesseract::TessBaseAPI scriptDetector;
    NSArray<NSString *> *__strong alphabet;

    Engine(NSString *directory) {
        environment.DisableTelemetryEvents();
        Ort::SessionOptions options;
        options.SetIntraOpNumThreads(4);
        options.SetInterOpNumThreads(1);
        detector = std::make_unique<Model>(environment, [directory stringByAppendingPathComponent:@"det.onnx"], options);
        recognizer = std::make_unique<Model>(environment, [directory stringByAppendingPathComponent:@"rec.onnx"], options);
        NSData *data = [NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:@"characters.json"]];
        alphabet = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (alphabet.count == 0 || scriptDetector.Init(directory.fileSystemRepresentation, "osd", tesseract::OEM_TESSERACT_ONLY) != 0 ||
            !scriptDetector.SetVariable("min_characters_to_try", "12")) {
            throw std::runtime_error("Unable to initialize OCR character data");
        }
        scriptDetector.SetPageSegMode(tesseract::PSM_OSD_ONLY);
        cv::setNumThreads(1);
    }

    std::vector<Quad> detect(const cv::Mat& image) {
        float scale = std::min(1.f, 960.f / std::max(image.cols, image.rows));
        int width = std::max(32, int(std::round(image.cols * scale / 32)) * 32);
        int height = std::max(32, int(std::round(image.rows * scale / 32)) * 32);
        cv::Mat pixels;
        cv::resize(image, pixels, {width, height});
        pixels.convertTo(pixels, CV_32FC3, 1.0 / 255);
        cv::subtract(pixels, cv::Scalar(.485, .456, .406), pixels);
        cv::divide(pixels, cv::Scalar(.229, .224, .225), pixels);
        auto output = detector->predict(pixels);
        auto shape = output.GetTensorTypeAndShapeInfo().GetShape();
        if (shape.size() != 4 || shape[2] != height || shape[3] != width) {
            throw std::runtime_error("Unexpected detection tensor shape");
        }
        cv::Mat probabilities(height, width, CV_32FC1, output.GetTensorMutableData<float>());
        cv::Mat mask = probabilities > .2;
        std::vector<std::vector<cv::Point>> contours;
        cv::findContours(mask, contours, cv::RETR_LIST, cv::CHAIN_APPROX_SIMPLE);
        std::vector<Quad> result;
        for (size_t index = 0; index < std::min<size_t>(1000, contours.size()); ++index) {
            auto rect = cv::minAreaRect(contours[index]);
            if (std::min(rect.size.width, rect.size.height) < 3) continue;
            Quad corners;
            rect.points(corners.data());
            auto bounds = cv::boundingRect(std::vector<cv::Point2f>(corners.begin(), corners.end()));
            bounds &= cv::Rect(0, 0, width, height);
            if (bounds.empty()) continue;
            cv::Mat inside = cv::Mat::zeros(bounds.size(), CV_8UC1);
            std::vector<cv::Point> relative;
            for (auto point : corners) relative.emplace_back(int(point.x - bounds.x), int(point.y - bounds.y));
            cv::fillConvexPoly(inside, relative, 1);
            if (cv::mean(probabilities(bounds), inside)[0] < .45) continue;
            float expansion = 1.4f * rect.size.area() / (2 * (rect.size.width + rect.size.height));
            rect.size.width += 2 * expansion;
            rect.size.height += 2 * expansion;
            if (std::min(rect.size.width, rect.size.height) < 5) continue;
            rect.points(corners.data());
            std::sort(corners.begin(), corners.end(), [](auto a, auto b) { return a.x < b.x; });
            if (corners[0].y > corners[1].y) std::swap(corners[0], corners[1]);
            if (corners[2].y > corners[3].y) std::swap(corners[2], corners[3]);
            std::swap(corners[1], corners[2]);
            std::swap(corners[2], corners[3]);
            for (auto& point : corners) {
                point.x = std::clamp(point.x * image.cols / width, 0.f, float(image.cols - 1));
                point.y = std::clamp(point.y * image.rows / height, 0.f, float(image.rows - 1));
            }
            result.push_back(corners);
        }
        return result;
    }

    static bool supportedScript(NSString *script) {
        return [@[@"Latin", @"Han", @"Japanese", @"Hiragana", @"Katakana"] containsObject:script];
    }

    NSString *confirmedScript(const cv::Mat& crop, float& confidence) {
        cv::Mat gray, resized, bordered;
        cv::cvtColor(crop, gray, cv::COLOR_BGR2GRAY);
        cv::resize(gray, resized, {std::max(1, int(std::round(gray.cols * 64.0 / gray.rows))), 64});
        if (cv::mean(resized)[0] < 128) cv::bitwise_not(resized, resized);
        cv::copyMakeBorder(resized, bordered, 12, 12, 12, 12, cv::BORDER_CONSTANT, cv::Scalar(255));
        scriptDetector.Clear();
        scriptDetector.SetImage(bordered.data, bordered.cols, bordered.rows, 1, int(bordered.step));
        scriptDetector.SetSourceResolution(150);
        int orientation = 0;
        float orientationConfidence = 0;
        const char *script = nullptr;
        if (!scriptDetector.DetectOrientationScript(&orientation, &orientationConfidence, &script, &confidence) ||
            !script || orientation != 0) return @"";
        return [NSString stringWithUTF8String:script];
    }

    static NSArray *box(const Quad& points, const cv::Mat& image) {
        float left = points[0].x, right = left, top = points[0].y, bottom = top;
        for (const auto& point : points) {
            left = std::min(left, point.x);
            right = std::max(right, point.x);
            top = std::min(top, point.y);
            bottom = std::max(bottom, point.y);
        }
        return @[@(left / image.cols), @(1 - bottom / image.rows), @((right - left) / image.cols), @((bottom - top) / image.rows)];
    }

    NSDictionary *readLine(const cv::Mat& image, const Quad& quad) {
        int width = std::max(2, int(std::round(std::max(cv::norm(quad[1] - quad[0]), cv::norm(quad[2] - quad[3])))));
        int height = std::max(2, int(std::round(std::max(cv::norm(quad[3] - quad[0]), cv::norm(quad[2] - quad[1])))));
        Quad target{{{0,0}, {float(width),0}, {float(width),float(height)}, {0,float(height)}}};
        cv::Mat transform = cv::getPerspectiveTransform(quad.data(), target.data());
        cv::Mat crop;
        cv::warpPerspective(image, crop, transform, {width,height}, cv::INTER_LINEAR, cv::BORDER_REPLICATE);
        float scriptConfidence = 0;
        NSString *script = confirmedScript(crop, scriptConfidence);
        auto unavailable = ^NSDictionary *{
            return @{@"text":@"", @"box":box(quad, image), @"characterBoxes":@[], @"script":script,
                     @"scriptConfidence":@(scriptConfidence), @"confidence":@0};
        };
        if (scriptConfidence < 5 || !supportedScript(script)) return unavailable();

        // A dominant script can hide a second script elsewhere on the same long line.
        if (width >= height * 12) {
            const int half = width / 2;
            for (cv::Rect part : {cv::Rect(0, 0, half, height), cv::Rect(half, 0, width - half, height)}) {
                float partConfidence = 0;
                NSString *partScript = confirmedScript(crop(part), partConfidence);
                if (partConfidence >= 5 &&
                    (!supportedScript(partScript) || ([script isEqualToString:@"Latin"] != [partScript isEqualToString:@"Latin"]))) {
                    return unavailable();
                }
            }
        }

        int natural = int(std::ceil(width * 48.0 / height));
        int tensorWidth = std::clamp(((natural + 7) / 8) * 8, 320, 1280);
        int contentWidth = std::min(natural, tensorWidth);
        cv::Mat resized, tensor = cv::Mat::zeros(48, tensorWidth, CV_32FC3);
        cv::resize(crop, resized, {contentWidth,48});
        resized.convertTo(tensor(cv::Rect(0,0,contentWidth,48)), CV_32FC3, 1.0/127.5, -1);
        auto output = recognizer->predict(tensor);
        auto shape = output.GetTensorTypeAndShapeInfo().GetShape();
        if (shape.size() != 3 || shape[2] != alphabet.count) {
            throw std::runtime_error("Unexpected recognition tensor shape");
        }
        const auto *scores = output.GetTensorData<float>();
        const int steps = int(shape[1]), classes = int(shape[2]);
        NSMutableString *text = [NSMutableString string];
        std::vector<float> centers;
        float confidenceSum = 0;
        float minimumConfidence = 1;
        int previous = 0, peakIndex = 0;
        float peakScore = 0;
        auto append = [&] {
            if (!previous) return;
            [text appendString:alphabet[previous]];
            centers.push_back(std::min(float(width), float((peakIndex + .5) * tensorWidth * width / (steps * contentWidth))));
            confidenceSum += peakScore;
            minimumConfidence = std::min(minimumConfidence, peakScore);
        };
        for (int step = 0; step < steps; ++step) {
            const float *start = scores + step * classes;
            const float *maximum = std::max_element(start, start + classes);
            int label = int(maximum - start);
            if (label != previous) {
                append();
                previous = label;
                peakIndex = step;
                peakScore = *maximum;
            } else if (*maximum > peakScore) {
                peakIndex = step;
                peakScore = *maximum;
            }
        }
        append();
        if (minimumConfidence < .45) return unavailable();

        // An ink run far from every CTC peak suggests that recognition omitted visible text.
        cv::Mat gray, ink;
        cv::cvtColor(crop, gray, cv::COLOR_BGR2GRAY);
        const int polarity = cv::mean(gray)[0] >= 128 ? cv::THRESH_BINARY_INV : cv::THRESH_BINARY;
        cv::threshold(gray, ink, 0, 255, polarity | cv::THRESH_OTSU);
        for (int column = 0; column < width; ++column) {
            if (cv::countNonZero(ink.col(column)) < std::max(2, height / 5)) continue;
            auto next = std::lower_bound(centers.begin(), centers.end(), float(column));
            const bool near = (next != centers.end() && *next - column <= height) ||
                (next != centers.begin() && column - *std::prev(next) <= height);
            if (!near) return unavailable();
        }

        NSMutableArray *characters = [NSMutableArray arrayWithCapacity:centers.size()];
        cv::Mat inverse = transform.inv();
        for (size_t index = 0; index < centers.size(); ++index) {
            float left = index == 0 ? 0 : (centers[index - 1] + centers[index]) / 2;
            float right = index + 1 == centers.size() ? float(width) : (centers[index] + centers[index + 1]) / 2;
            Quad boxPoints{{{left,0}, {right,0}, {right,float(height)}, {left,float(height)}}};
            auto source = std::vector<cv::Point2f>(boxPoints.begin(), boxPoints.end());
            cv::perspectiveTransform(source, source, inverse);
            std::copy(source.begin(), source.end(), boxPoints.begin());
            [characters addObject:box(boxPoints, image)];
        }
        float confidence = centers.empty() ? 0 : confidenceSum / centers.size();
        return @{@"text":text, @"box":box(quad, image), @"characterBoxes":characters, @"script":script,
                 @"scriptConfidence":@(scriptConfidence), @"confidence":@(confidence)};
    }
};
}

extern "C" void *stra_ocr_create(const char *path) {
    @autoreleasepool {
        try {
            return new Engine([NSString stringWithUTF8String:path]);
        } catch (const std::exception& error) {
            NSLog(@"Unable to load local OCR: %s", error.what());
            return nullptr;
        }
    }
}

extern "C" void stra_ocr_destroy(void *handle) {
    @autoreleasepool { delete static_cast<Engine *>(handle); }
}

extern "C" void stra_ocr_free(char *result) { std::free(result); }

extern "C" char *stra_ocr_run(void *handle, const unsigned char *rgba, int width, int height, double x, double y) {
    @autoreleasepool {
        try {
            auto& engine = *static_cast<Engine *>(handle);
            cv::Mat image;
            cv::cvtColor(cv::Mat(height, width, CV_8UC4, const_cast<unsigned char *>(rgba)), image, cv::COLOR_RGBA2BGR);
            NSMutableArray *lines = [NSMutableArray array];
            for (const auto& quad : engine.detect(image)) {
                NSArray<NSNumber *> *bounds = Engine::box(quad, image);
                // Keep a small margin for STra's tolerant word hit test.
                const bool nearPoint = x < 0 || (x >= bounds[0].doubleValue - .015 &&
                    x <= bounds[0].doubleValue + bounds[2].doubleValue + .015 &&
                    y >= bounds[1].doubleValue - .015 && y <= bounds[1].doubleValue + bounds[3].doubleValue + .015);
                if (nearPoint) [lines addObject:engine.readLine(image, quad)];
            }
            NSData *json = [NSJSONSerialization dataWithJSONObject:lines options:0 error:nil];
            NSString *string = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
            return string ? strdup(string.UTF8String) : nullptr;
        } catch (const std::exception& error) {
            NSLog(@"Local OCR failed: %s", error.what());
            return nullptr;
        }
    }
}
