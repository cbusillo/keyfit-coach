import { HAND, POSE_RIGHT_ARM, postureFrom } from "./posture.js";

const VISION_VERSION = "1.3.0";
const VISION_URL = `https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@${VISION_VERSION}`;
const HAND_MODEL =
    "https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task";
const POSE_MODEL =
    "https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_lite/float16/1/pose_landmarker_lite.task";
const POSE_EVERY_N_FRAMES = 2;
const ELBOW_VISIBLE = 0.5;
const ARM_SEGMENTS = [
    [POSE_RIGHT_ARM.shoulder, POSE_RIGHT_ARM.elbow],
    [POSE_RIGHT_ARM.elbow, POSE_RIGHT_ARM.wrist],
];

export async function listCameras() {
    const devices = await navigator.mediaDevices.enumerateDevices();
    return devices.filter((device) => device.kind === "videoinput");
}

/** @returns {Promise<Trackers>} */
async function loadTrackers() {
    const vision = await import(VISION_URL);
    const files = await vision.FilesetResolver.forVisionTasks(`${VISION_URL}/wasm`);
    const options = (modelAssetPath) => ({
        baseOptions: { modelAssetPath, delegate: "GPU" },
        runningMode: "VIDEO",
    });
    const [hand, pose] = await Promise.all([
        vision.HandLandmarker.createFromOptions(files, { ...options(HAND_MODEL), numHands: 1 }),
        vision.PoseLandmarker.createFromOptions(files, { ...options(POSE_MODEL), numPoses: 1 }),
    ]);
    return { hand, pose, handConnections: vision.HandLandmarker.HAND_CONNECTIONS };
}

/**
 * @typedef {{ detectForVideo: (video: HTMLVideoElement, timestamp: number) => any }} VideoTracker
 * @typedef {{ hand: VideoTracker, pose: VideoTracker, handConnections: { start: number, end: number }[] }} Trackers
 */

export class CameraTracker {
    constructor({ video, canvas, onPosture, measure = postureFrom }) {
        Object.assign(this, { video, canvas, onPosture, measure });
        /** @type {?Trackers} */
        this.trackers = null;
        this.stream = null;
        this.frameCount = 0;
        this.lastTimestamp = 0;
        this.pose = null;
    }

    get running() {
        return this.stream !== null;
    }

    async start(deviceId) {
        this.trackers ??= await loadTrackers();
        this.stream = await navigator.mediaDevices.getUserMedia({
            video: {
                deviceId: deviceId ? { exact: deviceId } : undefined,
                width: 1280,
                height: 720,
            },
            audio: false,
        });
        this.video.srcObject = this.stream;
        await this.video.play();
        this.video.requestVideoFrameCallback((now, metadata) => this.track(now, metadata));
        return this.stream.getVideoTracks()[0]?.label ?? "camera";
    }

    stop() {
        for (const track of this.stream?.getTracks() ?? []) {
            track.stop();
        }
        this.stream = null;
        this.video.srcObject = null;
        this.canvas.getContext("2d").clearRect(0, 0, this.canvas.width, this.canvas.height);
    }

    track(now, metadata) {
        if (!this.running) {
            return;
        }
        const timestamp = Math.max(this.lastTimestamp + 1, now);
        this.lastTimestamp = timestamp;
        const hand = this.trackers.hand.detectForVideo(this.video, timestamp);
        if (this.frameCount % POSE_EVERY_N_FRAMES === 0) {
            this.pose = this.trackers.pose.detectForVideo(this.video, timestamp);
        }
        this.frameCount += 1;
        const aspect = this.video.videoWidth / this.video.videoHeight;
        const posture = this.measure(hand, this.pose, aspect);
        this.draw(hand, this.pose);
        this.onPosture(metadata.captureTime ?? now, posture, {
            handFound: hand.landmarks.length > 0,
            elbowFound:
                (this.pose?.landmarks[0]?.[POSE_RIGHT_ARM.elbow]?.visibility ?? 0) > ELBOW_VISIBLE,
        });
        this.video.requestVideoFrameCallback((next, nextMetadata) =>
            this.track(next, nextMetadata),
        );
    }

    draw(hand, pose) {
        const { canvas, video } = this;
        canvas.width = video.videoWidth;
        canvas.height = video.videoHeight;
        const context = canvas.getContext("2d");
        context.clearRect(0, 0, canvas.width, canvas.height);
        context.lineWidth = 4;
        const line = (from, to, color) => {
            context.strokeStyle = color;
            context.beginPath();
            context.moveTo(from.x * canvas.width, from.y * canvas.height);
            context.lineTo(to.x * canvas.width, to.y * canvas.height);
            context.stroke();
        };
        const arm = pose?.landmarks[0];
        for (const [start, end] of arm ? ARM_SEGMENTS : []) {
            line(arm[start], arm[end], "#5aa9e6");
        }
        const landmarks = hand.landmarks[0];
        for (const connection of landmarks ? this.trackers.handConnections : []) {
            const isThumb = connection.end <= HAND.thumbTip && connection.start <= HAND.thumbTip;
            line(
                landmarks[connection.start],
                landmarks[connection.end],
                isThumb ? "#f2b84b" : "#5cc87a",
            );
        }
    }
}
