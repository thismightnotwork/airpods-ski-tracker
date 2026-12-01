import { useState, useEffect, useRef } from "react";
import { View, Text, Button, StyleSheet, ScrollView } from "react-native";
import { isAvailable, start, stop, calibrate, MotionSample } from "airpods-motion";

export default function Home() {
  const [running, setRunning] = useState(false);
  const [leftAngle, setLeftAngle] = useState(0);
  const [rightAngle, setRightAngle] = useState(0);
  const [count, setCount] = useState(0);
  const [available, setAvailable] = useState(false);
  const baseline = useRef<{ left?: number; right?: number }>({});
  const calibSamples = useRef<{ side: string; roll: number }[]>([]);

  useEffect(() => {
    setAvailable(isAvailable());
  }, []);

  const startLogging = () => {
    calibSamples.current = [];
    start((s: MotionSample) => {
      calibSamples.current.push({ side: s.side, roll: s.roll });
      const base = baseline.current[s.side as "left" | "right"];
      const angle = base != null ? (s.roll - base) * (180 / Math.PI) : s.roll * (180 / Math.PI);
      if (s.side === "left") setLeftAngle(angle);
      if (s.side === "right") setRightAngle(angle);
      setCount((c) => c + 1);
    });
    setRunning(true);
  };

  const doCalibrate = () => {
    const b = calibrate(calibSamples.current);
    baseline.current = { left: b.left, right: b.right };
    calibSamples.current = [];
  };

  const stopLogging = () => {
    stop();
    setRunning(false);
  };

  return (
    <ScrollView contentContainerStyle={styles.container}>
      <Text style={styles.title}>AirPods Ski Tracker</Text>
      <Text style={styles.status}>{available ? "Motion available" : "Motion unavailable"}</Text>

      <View style={styles.row}>
        <View style={styles.card}>
          <Text style={styles.label}>Left boot</Text>
          <Text style={styles.angle}>{leftAngle.toFixed(0)}°</Text>
        </View>
        <View style={styles.card}>
          <Text style={styles.label}>Right boot</Text>
          <Text style={styles.angle}>{rightAngle.toFixed(0)}°</Text>
        </View>
      </View>

      <Text style={styles.count}>Samples: {count}</Text>

      <View style={styles.buttons}>
        {!running ? (
          <Button title="Calibrate & Start" onPress={startLogging} />
        ) : (
          <>
            <Button title="Capture Baseline (stand neutral)" onPress={doCalibrate} />
            <Button title="Stop" onPress={stopLogging} color="red" />
          </>
        )}
      </View>

      <Text style={styles.note}>
        Turn OFF Automatic Ear Detection in Bluetooth settings, or motion stops when boots leave the ground.
      </Text>
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  container: { padding: 24, alignItems: "center" },
  title: { fontSize: 22, fontWeight: "bold", marginBottom: 8 },
  status: { color: "#666", marginBottom: 16 },
  row: { flexDirection: "row", gap: 16, marginBottom: 16 },
  card: { backgroundColor: "#f2f2f2", padding: 24, borderRadius: 16, alignItems: "center", minWidth: 120 },
  label: { fontSize: 12, color: "#666" },
  angle: { fontSize: 36, fontWeight: "bold" },
  count: { color: "#666", marginBottom: 16 },
  buttons: { gap: 8, width: "100%" },
  note: { fontSize: 11, color: "#999", marginTop: 24, textAlign: "center" },
});
