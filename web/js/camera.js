import { HAND, POSE_ARMS } from "./posture.js";

const VISION_VERSION = "1.3.0";
const VISION_URL = `https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@${VISION_VERSION}`;
const HAND_MODEL =
    "https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task";
const POSE_MODEL =
    "https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_lite/float16/1/pose_landmarker_lite.task";
const POSE_EVERY_N_FRAMES = 2;
const POSE_EVERY_N_FRAMES_WHEN_SLOW = 6;
const SLOW_INFERENCE_MS = 33;
const INFERENCE_SMOOTHING = 0.1;
const HAND_CONFIDENCE = 0.7;
const HAND_TRACKING_CONFIDENCE = 0.6;
const ELBOW_VISIBLE = 0.5;
const ARM_SEGMENTS = Object.values(POSE_ARMS).flatMap((arm) => [
    [arm.shoulder, arm.elbow],
    [arm.elbow, arm.wrist],
]);

const VIDEO_SIZE = { width: 1280, height: 720 };
const LUMA_SAMPLE_WIDTH = 32;
const LUMA_SAMPLE_HEIGHT = 18;
const MAX_ERROR_LENGTH = 200;

export function meanLuma(video) {
    if (!video.videoWidth) {
        return null;
    }
    const canvas = document.createElement("canvas");
    canvas.width = LUMA_SAMPLE_WIDTH;
    canvas.height = LUMA_SAMPLE_HEIGHT;
    const context = canvas.getContext("2d", { willReadFrequently: true });
    context.drawImage(video, 0, 0, canvas.width, canvas.height);
    const pixels = context.getImageData(0, 0, canvas.width, canvas.height).data;
    let total = 0;
    for (let index = 0; index < pixels.length; index += 4) {
        total += 0.2126 * pixels[index] + 0.7152 * pixels[index + 1] + 0.0722 * pixels[index + 2];
    }
    return total / (pixels.length / 4);
}

async function openCamera(deviceId, facingMode) {
    const request = (video) =>
        navigator.mediaDevices.getUserMedia({ video: { ...VIDEO_SIZE, ...video }, audio: false });
    if (deviceId) {
        try {
            return await request({ deviceId: { exact: deviceId } });
        } catch {
            return request({});
        }
    }
    return request(facingMode ? { facingMode: { ideal: facingMode } } : {});
}

export function preferredCamera(cameras) {
    const back = cameras.filter((camera) => /back/i.test(camera.label));
    return (
        back.find((camera) => !/ultra|tele|dual|triple|lidar/i.test(camera.label)) ??
        back[0] ??
        null
    );
}

export async function listCameras() {
    const devices = await navigator.mediaDevices.enumerateDevices();
    return devices.filter((device) => device.kind === "videoinput");
}

/** @returns {Promise<Trackers>} */
async function loadTrackers(delegate) {
    const vision = await import(VISION_URL);
    const files = await vision.FilesetResolver.forVisionTasks(`${VISION_URL}/wasm`);
    const options = (modelAssetPath) => ({
        baseOptions: { modelAssetPath, delegate },
        runningMode: "VIDEO",
    });
    const [hand, pose] = await Promise.all([
        vision.HandLandmarker.createFromOptions(files, {
            ...options(HAND_MODEL),
            numHands: 2,
            minHandDetectionConfidence: HAND_CONFIDENCE,
            minHandPresenceConfidence: HAND_CONFIDENCE,
            minTrackingConfidence: HAND_TRACKING_CONFIDENCE,
        }),
        vision.PoseLandmarker.createFromOptions(files, { ...options(POSE_MODEL), numPoses: 1 }),
    ]);
    return { hand, pose, handConnections: vision.HandLandmarker.HAND_CONNECTIONS };
}

/**
 * @typedef {{ detectForVideo: (video: HTMLVideoElement, timestamp: number) => any }} VideoTracker
 * @typedef {{ hand: VideoTracker, pose: VideoTracker, handConnections: { start: number, end: number }[] }} Trackers
 */

export class CameraTracker {
    constructor({ video, canvas, onPosture, measure }) {
        Object.assign(this, { video, canvas, onPosture, measure });
        /** @type {?Trackers} */
        this.trackers = null;
        this.stream = null;
        this.frameCount = 0;
        this.lastTimestamp = 0;
        this.generation = 0;
        this.pose = null;
        this.delegate = "GPU";
        this.framesSeen = 0;
        this.inferenceMs = 0;
        this.latestFrame = null;
        this.firstLuma = null;
        this.lastError = null;
    }

    async useCpu() {
        this.delegate = "CPU";
        this.trackers = await loadTrackers(this.delegate);
    }

    get running() {
        return this.stream !== null;
    }

    /** @param {{ deviceId?: ?string, facingMode?: ?string }} [request] */
    async start({ deviceId = null, facingMode = null } = {}) {
        this.stopStream();
        this.stream = await openCamera(deviceId, facingMode);
        this.generation += 1;
        this.lastError = null;
        const generation = this.generation;
        this.video.srcObject = this.stream;
        await this.video.play();
        this.firstLuma = await this.lumaOfNextFrame();
        this.trackers ??= await loadTrackers(this.delegate);
        this.video.requestVideoFrameCallback((now, metadata) =>
            this.track(now, metadata, generation),
        );
        const track = this.stream.getVideoTracks()[0];
        return { label: track?.label ?? "camera", deviceId: track?.getSettings().deviceId ?? null };
    }

    lumaOfNextFrame() {
        return new Promise((resolve) =>
            this.video.requestVideoFrameCallback(() => resolve(meanLuma(this.video))),
        );
    }

    stopStream() {
        for (const track of this.stream?.getTracks() ?? []) {
            track.stop();
        }
        this.stream = null;
    }

    stop() {
        this.stopStream();
        this.video.srcObject = null;
        this.canvas.getContext("2d").clearRect(0, 0, this.canvas.width, this.canvas.height);
    }

    track(now, metadata, generation) {
        if (!this.running || generation !== this.generation) {
            return;
        }
        this.framesSeen += 1;
        try {
            this.firstLuma ??= meanLuma(this.video);
            this.measureFrame(now, metadata);
        } catch (error) {
            this.lastError = String(error?.message ?? error).slice(0, MAX_ERROR_LENGTH);
        } finally {
            this.video.requestVideoFrameCallback((next, nextMetadata) =>
                this.track(next, nextMetadata, generation),
            );
        }
    }

    get poseEvery() {
        return this.inferenceMs > SLOW_INFERENCE_MS
            ? POSE_EVERY_N_FRAMES_WHEN_SLOW
            : POSE_EVERY_N_FRAMES;
    }

    measureFrame(now, metadata) {
        const started = performance.now();
        const timestamp = Math.max(this.lastTimestamp + 1, now);
        this.lastTimestamp = timestamp;
        const hand = this.trackers.hand.detectForVideo(this.video, timestamp);
        if (this.frameCount % this.poseEvery === 0) {
            this.pose = this.trackers.pose.detectForVideo(this.video, timestamp);
        }
        this.frameCount += 1;
        const finished = performance.now();
        this.inferenceMs += (finished - started - this.inferenceMs) * INFERENCE_SMOOTHING;
        this.latestFrame = { capturedMs: metadata.captureTime ?? now, processedMs: finished };
        const aspect = this.video.videoWidth / this.video.videoHeight;
        const posture = this.measure(hand, this.pose, aspect);
        this.draw(hand, this.pose);
        this.onPosture(metadata.captureTime ?? now, posture, {
            hands: Object.keys(posture ?? {}),
            elbows: Object.entries(POSE_ARMS)
                .filter(
                    ([, arm]) =>
                        (this.pose?.landmarks[0]?.[arm.elbow]?.visibility ?? 0) > ELBOW_VISIBLE,
                )
                .map(([side]) => side),
        });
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
        const body = pose?.landmarks[0];
        for (const [start, end] of body ? ARM_SEGMENTS : []) {
            if (Math.min(body[start].visibility ?? 1, body[end].visibility ?? 1) > ELBOW_VISIBLE) {
                line(body[start], body[end], "#5aa9e6");
            }
        }
        for (const landmarks of hand.landmarks) {
            for (const connection of this.trackers.handConnections) {
                const isThumb =
                    connection.end <= HAND.thumbTip && connection.start <= HAND.thumbTip;
                line(
                    landmarks[connection.start],
                    landmarks[connection.end],
                    isThumb ? "#f2b84b" : "#5cc87a",
                );
            }
        }
    }
}
