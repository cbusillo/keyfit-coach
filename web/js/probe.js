const SAMPLE_WIDTH = 32;
const SAMPLE_HEIGHT = 18;
const FRAMES_TO_WATCH = 30;
const FRAME_WAIT_MS = 4000;
const COACH_SIZE = { width: 1280, height: 720 };

const byId = (id) => document.getElementById(id);
const session = `probe-${new Date().toISOString().slice(0, 19)}`;

function lumaOf(source) {
    const canvas = document.createElement("canvas");
    canvas.width = SAMPLE_WIDTH;
    canvas.height = SAMPLE_HEIGHT;
    const context = canvas.getContext("2d", { willReadFrequently: true });
    context.drawImage(source, 0, 0, SAMPLE_WIDTH, SAMPLE_HEIGHT);
    const pixels = context.getImageData(0, 0, SAMPLE_WIDTH, SAMPLE_HEIGHT).data;
    let total = 0;
    for (let index = 0; index < pixels.length; index += 4) {
        total += 0.2126 * pixels[index] + 0.7152 * pixels[index + 1] + 0.0722 * pixels[index + 2];
    }
    return Math.round((total / (pixels.length / 4)) * 10) / 10;
}

function firstPixel(source) {
    const canvas = document.createElement("canvas");
    canvas.width = SAMPLE_WIDTH;
    canvas.height = SAMPLE_HEIGHT;
    const context = canvas.getContext("2d", { willReadFrequently: true });
    context.drawImage(source, 0, 0, SAMPLE_WIDTH, SAMPLE_HEIGHT);
    return [...context.getImageData(SAMPLE_WIDTH / 2, SAMPLE_HEIGHT / 2, 1, 1).data];
}

async function lumaThreeWays(video) {
    const ways = {
        drawImage: lumaOf(video),
        middlePixelRgba: firstPixel(video),
        bitmap: null,
        videoFrame: null,
    };
    try {
        ways.bitmap = lumaOf(await createImageBitmap(video));
    } catch (error) {
        ways.bitmap = `error: ${error.message}`;
    }
    try {
        const frame = new VideoFrame(video);
        ways.videoFrame = lumaOf(frame);
        frame.close();
    } catch (error) {
        ways.videoFrame = `error: ${error.message}`;
    }
    return ways;
}

function nextFrame(video) {
    return new Promise((resolve) => {
        const timer = setTimeout(() => resolve(false), FRAME_WAIT_MS);
        video.requestVideoFrameCallback(() => {
            clearTimeout(timer);
            resolve(true);
        });
    });
}

function newVideo(offscreen) {
    const video = Object.assign(document.createElement("video"), {
        muted: true,
        playsInline: true,
        autoplay: true,
    });
    video.setAttribute("playsinline", "");
    video.setAttribute("muted", "");
    video.className = offscreen ? "probe-video offscreen" : "probe-video";
    byId("probe-videos").append(video);
    return video;
}

async function watch(video, stream) {
    video.srcObject = stream;
    await video.play();
    const lumas = [];
    let frames = 0;
    const started = performance.now();
    while (frames < FRAMES_TO_WATCH && (await nextFrame(video))) {
        frames += 1;
        if (frames === 1 || frames === 10 || frames === FRAMES_TO_WATCH) {
            lumas.push({ frame: frames, ...(await lumaThreeWays(video)) });
        }
    }
    const track = stream.getVideoTracks()[0];
    return {
        frames,
        framesPerSecond: Math.round((frames / ((performance.now() - started) / 1000)) * 10) / 10,
        lumas,
        videoSize: [video.videoWidth, video.videoHeight],
        readyState: video.readyState,
        paused: video.paused,
        track: {
            label: track?.label,
            muted: track?.muted,
            readyState: track?.readyState,
            enabled: track?.enabled,
        },
        settings: track?.getSettings(),
    };
}

function stop(stream) {
    for (const track of stream?.getTracks() ?? []) {
        track.stop();
    }
}

async function backCameraId() {
    const cameras = (await navigator.mediaDevices.enumerateDevices()).filter(
        (device) => device.kind === "videoinput",
    );
    return cameras.find((camera) => /^back camera$/i.test(camera.label))?.deviceId ?? null;
}

function redCanvas() {
    const canvas = document.createElement("canvas");
    canvas.width = 320;
    canvas.height = 180;
    const context = canvas.getContext("2d");
    context.fillStyle = "rgb(255, 0, 0)";
    context.fillRect(0, 0, canvas.width, canvas.height);
    return canvas;
}

const CONTROLS = [
    {
        name: "control: a red canvas read back (expect about 54)",
        run: async () => {
            const canvas = redCanvas();
            return { luma: lumaOf(canvas), middlePixelRgba: firstPixel(canvas) };
        },
    },
    {
        name: "control: a red canvas played as video, then read back (expect about 54)",
        run: async () => {
            const canvas = redCanvas();
            const context = canvas.getContext("2d");
            let painting = true;
            const paint = () => {
                context.fillRect(0, 0, canvas.width, canvas.height);
                if (painting) {
                    requestAnimationFrame(paint);
                }
            };
            paint();
            const stream = canvas.captureStream(30);
            const video = newVideo(false);
            try {
                return await watch(video, stream);
            } finally {
                painting = false;
                stop(stream);
                video.remove();
            }
        },
    },
];

const EXPERIMENTS = [
    {
        name: "environment camera, plain request",
        run: async () => single({ facingMode: "environment" }),
    },
    {
        name: "the coach's request (environment, 1280x720)",
        run: async () => single({ facingMode: "environment", ...COACH_SIZE }),
    },
    {
        name: "Back Camera by its id, 1280x720 (the coach after a restart)",
        run: async () => {
            const id = await backCameraId();
            return id
                ? single({ deviceId: { exact: id }, ...COACH_SIZE })
                : { skipped: "no camera labelled Back Camera" };
        },
    },
    {
        name: "video element moved off screen",
        run: async () => single({ facingMode: "environment" }, true),
    },
    {
        name: "one video element reused for a second stream (the coach's restart)",
        run: async () => {
            const video = newVideo(false);
            const first = await navigator.mediaDevices.getUserMedia({
                video: { facingMode: "environment" },
            });
            const before = await watch(video, first);
            stop(first);
            const second = await navigator.mediaDevices.getUserMedia({
                video: { facingMode: "environment" },
            });
            const after = await watch(video, second);
            stop(second);
            video.remove();
            return { before, after };
        },
    },
    {
        name: "a second request for the same camera while the first runs",
        run: async () => {
            const firstVideo = newVideo(false);
            const first = await navigator.mediaDevices.getUserMedia({
                video: { facingMode: "environment" },
            });
            const alone = await watch(firstVideo, first);
            const secondVideo = newVideo(false);
            const second = await navigator.mediaDevices.getUserMedia({
                video: { facingMode: "environment" },
            });
            const secondResult = await watch(secondVideo, second);
            const firstAfter = await watch(firstVideo, first);
            stop(first);
            stop(second);
            firstVideo.remove();
            secondVideo.remove();
            return { alone, second: secondResult, firstAfter };
        },
    },
];

async function single(video, offscreen = false) {
    const element = newVideo(offscreen);
    const stream = await navigator.mediaDevices.getUserMedia({ video, audio: false });
    try {
        return await watch(element, stream);
    } finally {
        stop(stream);
        element.remove();
    }
}

function environment() {
    return {
        userAgent: navigator.userAgent,
        standalone:
            matchMedia("(display-mode: standalone)").matches || navigator.standalone === true,
        visibility: document.visibilityState,
        tapActive: navigator.userActivation?.isActive ?? null,
        tapEver: navigator.userActivation?.hasBeenActive ?? null,
    };
}

async function runExperiment(experiment, trigger) {
    const context = environment();
    let result;
    try {
        result = await experiment.run();
    } catch (error) {
        result = { error: `${error.name}: ${error.message}` };
    }
    const record = {
        kind: "cameraProbe",
        session,
        experiment: experiment.name,
        trigger,
        ...context,
        result,
    };
    show(record);
    await fetch("/api/trials", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(record),
    });
}

function show(record) {
    const first =
        record.result?.lumas?.[0] ??
        record.result?.before?.lumas?.[0] ??
        record.result?.alone?.lumas?.[0];
    const luma = record.result?.luma;
    const line =
        record.result?.error ??
        record.result?.skipped ??
        (luma === undefined ? `brightness ${JSON.stringify(first)}` : `brightness ${luma}`);
    byId("probe-log").append(
        Object.assign(document.createElement("li"), {
            textContent: `${record.trigger}: ${record.experiment}: ${line}`,
        }),
    );
}

async function runWithoutTap() {
    byId("probe-status").textContent = "Checking that this page can read pictures back…";
    for (const control of CONTROLS) {
        await runExperiment(control, "control");
    }
    byId("probe-status").textContent = "Testing without a tap…";
    await runExperiment(EXPERIMENTS[0], "no tap");
    byId("probe-status").textContent = "Now tap “Run the tests” once.";
    byId("probe-run").hidden = false;
}

byId("probe-run").addEventListener("click", async () => {
    byId("probe-run").hidden = true;
    for (const [index, experiment] of EXPERIMENTS.entries()) {
        byId("probe-status").textContent = `Test ${index + 1} of ${EXPERIMENTS.length}…`;
        await runExperiment(experiment, index === 0 ? "tap" : "after tap");
    }
    byId("probe-status").textContent =
        "Done. The results are saved on the Mac; you can close this page.";
});

void runWithoutTap();
