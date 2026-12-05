const ROUND_TRIPS = 8;

async function readServerTime() {
    const response = await fetch("/api/time", { cache: "no-store" });
    return (await response.json()).ms;
}

export class ServerClock {
    constructor(readTime = readServerTime) {
        this.readTime = readTime;
        this.offset = null;
    }

    async sync() {
        let best = null;
        for (let trip = 0; trip < ROUND_TRIPS; trip += 1) {
            const sentMs = performance.now();
            const serverMs = await this.readTime();
            const receivedMs = performance.now();
            const roundTripMs = receivedMs - sentMs;
            if (!best || roundTripMs < best.roundTripMs) {
                best = { roundTripMs, offset: serverMs - (sentMs + receivedMs) / 2 };
            }
        }
        this.offset = best.offset;
        return best.roundTripMs;
    }

    serverTimeAt(pageMs) {
        return pageMs + this.offset;
    }

    pageTimeAt(serverMs) {
        return serverMs - this.offset;
    }
}
