import { requireNativeModule } from "expo-modules-core";

const AirPodsMotion = requireNativeModule("AirPodsMotion");

export type MotionSample = {
  timestamp: number;
  side: "left" | "right" | "unknown";
  roll: number;
  pitch: number;
  yaw: number;
  userAccelMagnitude: number;
  rotationRateMagnitude: number;
  sensorLocationRaw: number;
};

export function isAvailable(): boolean {
  return AirPodsMotion.isAvailable();
}

export function start(onMotion: (s: MotionSample) => void): void {
  const sub = AirPodsMotion.addListener("onMotion", onMotion);
  AirPodsMotion.start();
  // store subscription globally
  (global as any).__airpodsSub = sub;
}

export function stop(): void {
  AirPodsMotion.stop();
  const sub = (global as any).__airpodsSub;
  if (sub) sub.remove();
}

export function calibrate(samples: { side: string; roll: number }[]): Record<string, number> {
  return AirPodsMotion.calibrate(samples);
}
