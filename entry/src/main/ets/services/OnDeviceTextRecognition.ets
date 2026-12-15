import { textRecognition } from '@kit.CoreVisionKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

let recognitionTail: Promise<void> = Promise.resolve();

export function onDeviceTextRecognitionAvailable(): boolean {
  return canIUse('SystemCapability.AI.OCR.TextRecognition');
}

/** The platform recognizer is shared, while the caller retains its pixel map. */
export function recognizeOnDeviceText(pixels: image.PixelMap, unavailable: string): Promise<string> {
  const result: Promise<string> = recognitionTail.then(async (): Promise<string> => {
    if (!onDeviceTextRecognitionAvailable()) { throw new Error(unavailable); }
    try {
      if (!await textRecognition.init()) { throw new Error(unavailable); }
      const recognized: textRecognition.TextRecognitionResult = await textRecognition.recognizeText({ pixelMap: pixels });
      return recognized.value;
    } finally {
      try {
        await textRecognition.release();
      } catch (_releaseError) {
        hilog.warn(0x0001, 'OnDeviceTextRecognition', 'OCR service release failed');
      }
    }
  });
  recognitionTail = result.then((): void => {}, (_error: Error): void => {});
  return result;
}
