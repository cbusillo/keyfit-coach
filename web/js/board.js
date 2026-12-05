import { BoardClock } from "./clock.js";
import { parseLine } from "./lines.js";

const VENDOR_ID = 0xcb00;
const PRODUCT_ID = 0x0001;
const CONSOLE_USAGE_PAGE = 0xff31;
const FILTER = { vendorId: VENDOR_ID, productId: PRODUCT_ID, usagePage: CONSOLE_USAGE_PAGE };

function isConsole(device) {
    return (
        device.vendorId === VENDOR_ID &&
        device.productId === PRODUCT_ID &&
        device.collections.some((collection) => collection.usagePage === CONSOLE_USAGE_PAGE)
    );
}

/**
 * @typedef {object} WebHid
 * @property {() => Promise<any[]>} getDevices
 * @property {(options: { filters: object[] }) => Promise<any[]>} requestDevice
 * @property {(type: string, listener: (event: any) => void) => void} addEventListener
 */

/** @returns {WebHid} */
function webHid() {
    return navigator["hid"];
}

export class Board extends EventTarget {
    device = null;
    pending = "";
    clock = new BoardClock();
    decoder = new TextDecoder();

    get supported() {
        return "hid" in navigator;
    }

    async reconnect() {
        const devices = await webHid().getDevices();
        const found = devices.find(isConsole);
        if (found) {
            await this.open(found);
        }
    }

    async choose() {
        const devices = await webHid().requestDevice({ filters: [FILTER] });
        const found = devices.find(isConsole);
        if (found) {
            await this.open(found);
        }
    }

    watchPlugging() {
        webHid().addEventListener(
            "connect",
            (event) => isConsole(event.device) && this.open(event.device),
        );
        webHid().addEventListener("disconnect", (event) => {
            if (event.device === this.device) {
                this.device = null;
                this.dispatchEvent(new CustomEvent("status", { detail: { connected: false } }));
            }
        });
    }

    async open(device) {
        if (!device.opened) {
            await device.open();
        }
        if (this.device !== device) {
            device.addEventListener("inputreport", (event) => this.receive(event));
        }
        this.device = device;
        this.clock = new BoardClock();
        this.dispatchEvent(new CustomEvent("status", { detail: { connected: true } }));
    }

    receive(event) {
        const pageMs = performance.now();
        const bytes = new Uint8Array(
            event.data.buffer,
            event.data.byteOffset,
            event.data.byteLength,
        );
        const end = bytes.indexOf(0);
        this.pending += this.decoder.decode(end === -1 ? bytes : bytes.subarray(0, end));
        const lines = this.pending.split("\n");
        this.pending = lines.pop();
        for (const line of lines) {
            this.emitLine(line, pageMs);
        }
    }

    emitLine(line, pageMs) {
        const parsed = parseLine(line);
        if (!parsed) {
            return;
        }
        if (Number.isFinite(parsed.boardMs)) {
            this.clock.observe(pageMs, parsed.boardMs);
        }
        this.dispatchEvent(new CustomEvent(parsed.type, { detail: { ...parsed, pageMs } }));
    }
}
