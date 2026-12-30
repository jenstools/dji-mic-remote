// Local one-shot decoder. Only accepts Mic Remote's fixed PCM16 / 48 kHz mono WAV.
// Audio never touches the filesystem. The model and VAD are read-only resources.
#import <Foundation/Foundation.h>
#import <Accelerate/Accelerate.h>
#import "tinyasr.h"

static BOOL drain(tinyasr_file *file, NSMutableString *output) {
    const char *json;
    while ((json = tinyasr_file_next(file))) {
        NSData *bytes = [NSData dataWithBytes:json length:strlen(json)];
        NSArray *words = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
        if (![words isKindOfClass:NSArray.class]) return NO;
        for (NSDictionary *word in words) {
            if (![word isKindOfClass:NSDictionary.class]) return NO;
            NSString *text = word[@"text"];
            if (![text isKindOfClass:NSString.class]) return NO;
            if (output.length && ![word[@"join"] boolValue]) [output appendString:@" "];
            [output appendString:text];
        }
    }
    return YES;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) return 1;
        uint8_t header[44];
        if (fread(header, 1, 44, stdin) != 44 ||
            memcmp(header, "RIFF", 4) || memcmp(header + 8, "WAVEfmt ", 8) ||
            memcmp(header + 20, "\x01\x00\x01\x00\x80\xbb\x00\x00", 8) ||
            memcmp(header + 32, "\x02\x00\x10\x00" "data", 8)) return 2;
        uint32_t bytes;
        memcpy(&bytes, header + 40, 4);
        if (bytes < 6 || (bytes & 1) || bytes > 190 * 96000) return 2;
        size_t n = bytes / 2;
        int16_t *raw = malloc(bytes);
        if (!raw || fread(raw, 1, bytes, stdin) != bytes) return 2;
        // Low-pass before 3:1 decimation. Match the fixed input rate of the LC3 decoder.
        const int half = 36, taps = 2 * half + 1;
        float kernel[taps], norm = 0;
        for (int i = -half; i <= half; i++) {
            double x = i * M_PI, cutoff = 0.30;
            kernel[i + half] = (i == 0 ? cutoff : sin(x * cutoff) / x) * (0.54 + 0.46 * cos(x / half));
            norm += kernel[i + half];
        }
        for (int k = 0; k < taps; k++) kernel[k] /= norm * 32768;
        float *input = calloc(n + taps, sizeof(float)), *pcm = calloc(n / 3, sizeof(float));
        if (!input || !pcm) return 3;
        vDSP_vflt16(raw, 1, input + half, 1, n);
        vDSP_desamp(input, 3, kernel, pcm, n / 3, taps);
        free(input); free(raw);
        char err[512] = {0};
        tinyasr_models *model = tinyasr_load_file(argv[1], argv[2], err, sizeof(err));
        if (!model) return 4;
        tinyasr_set_threads(model, 4);
        tinyasr_file *file = tinyasr_file_new(model, "de", 4, err, sizeof(err));
        if (!file) return 5;
        NSMutableString *output = [NSMutableString string];
        for (size_t pos = 0; pos < n / 3; pos += 16000) {
            tinyasr_file_push(file, pcm + pos, MIN(16000, n / 3 - pos));
            if (!drain(file, output)) return 6;
        }
        tinyasr_file_finish(file);
        if (!drain(file, output)) return 6;
        puts(output.UTF8String);
        free(pcm);
        tinyasr_file_free(file);
        tinyasr_free(model);
        return 0;
    }
}
