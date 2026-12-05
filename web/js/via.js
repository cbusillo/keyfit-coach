export const VIA_USAGE_PAGE = 0xff60;
const REPORT_LENGTH = 32;
const BUFFER_CHUNK = 28;
const ANSWER_TIMEOUT_MS = 1000;
const COMMAND = { layerCount: 0x11, getBuffer: 0x12, setKeycode: 0x05 };

export class ViaClient {
    constructor(device) {
        this.device = device;
        this.queue = Promise.resolve();
        this.awaiting = null;
        device.addEventListener("inputreport", (event) => this.awaiting?.(event));
    }

    command(bytes) {
        const run = () => this.send(bytes);
        const result = this.queue.then(run, run);
        this.queue = result.catch(() => null);
        return result;
    }

    send(bytes) {
        return new Promise((resolve, reject) => {
            const timer = setTimeout(() => {
                this.awaiting = null;
                reject(new Error("The keyboard did not answer a key-change request"));
            }, ANSWER_TIMEOUT_MS);
            this.awaiting = (event) => {
                const reply = new Uint8Array(
                    event.data.buffer,
                    event.data.byteOffset,
                    event.data.byteLength,
                );
                if (reply[0] !== bytes[0]) {
                    return;
                }
                clearTimeout(timer);
                this.awaiting = null;
                resolve(reply.slice());
            };
            const report = new Uint8Array(REPORT_LENGTH);
            report.set(bytes);
            this.device.sendReport(0, report).catch(reject);
        });
    }

    async layerCount() {
        return (await this.command([COMMAND.layerCount]))[1];
    }

    async readKeymap(layerCount, rows, cols) {
        const bytes = new Uint8Array(layerCount * rows * cols * 2);
        for (let offset = 0; offset < bytes.length; offset += BUFFER_CHUNK) {
            const size = Math.min(BUFFER_CHUNK, bytes.length - offset);
            const reply = await this.command([COMMAND.getBuffer, offset >> 8, offset & 0xff, size]);
            bytes.set(reply.subarray(4, 4 + size), offset);
        }
        return keymapFromBytes(bytes, layerCount, rows, cols);
    }

    setKeycode(layer, row, col, value) {
        return this.command([COMMAND.setKeycode, layer, row, col, value >> 8, value & 0xff]);
    }
}

export function keymapFromBytes(bytes, layerCount, rows, cols) {
    const at = (layer, row, col) => ((layer * rows + row) * cols + col) * 2;
    return Array.from({ length: layerCount }, (_, layer) =>
        Array.from({ length: rows }, (_, row) =>
            Array.from(
                { length: cols },
                (_, col) => (bytes[at(layer, row, col)] << 8) | bytes[at(layer, row, col) + 1],
            ),
        ),
    );
}
