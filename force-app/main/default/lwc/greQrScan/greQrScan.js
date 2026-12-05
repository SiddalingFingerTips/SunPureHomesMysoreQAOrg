import { LightningElement, api } from 'lwc';
import { loadScript } from 'lightning/platformResourceLoader';
import { getBarcodeScanner } from 'lightning/mobileCapabilities';
import JSQR from '@salesforce/resourceUrl/jsQR';

const MAX_UPLOAD_BYTES = 10 * 1024 * 1024;
const MAX_UPLOAD_SIDE = 1600;

/**
 * GRE Reception Console - QR reader.
 * Salesforce mobile app: native scanner. Desktop / tablet browser: camera + jsQR, image upload as fallback.
 * Decodes only; the parent (greReceptionConsole) sends { text, scanId } to the server, which validates
 * the code, the project and the visit (never trusted here). Same approach as siteVisitScanner.
 */
export default class GreQrScan extends LightningElement {
    @api busy = false;

    cameraError;
    stream;
    frameHandle;
    jsQrReady;
    scanId;
    detected = false;
    useCamera = false;

    connectedCallback() {
        this.scanId = this.newScanId();
    }

    renderedCallback() {
        if (this.started) return;
        this.started = true;
        this.start();
    }

    disconnectedCallback() {
        this.stopCamera();
    }

    newScanId() {
        if (window.crypto && window.crypto.randomUUID) return window.crypto.randomUUID();
        const bytes = new Uint8Array(16);
        window.crypto.getRandomValues(bytes);
        return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
    }

    async start() {
        const native = getBarcodeScanner();
        if (native && native.isAvailable()) {
            native.beginCapture({
                barcodeTypes: [native.barcodeTypes.QR],
                instructionText: 'Point the camera at the customer\'s QR pass',
                successText: 'Checking...',
                showSuccessCheckMark: true,
                vibrateOnSuccess: true,
                enableBulkScan: false,
                enableMultiScan: false
            }).then((code) => {
                native.endCapture();
                this.emit(code && code.value);
            }).catch(() => {
                native.endCapture();
                this.dispatchEvent(new CustomEvent('close'));
            });
            return;
        }
        this.useCamera = true;
        try {
            await this.ensureJsQr();
            await this.nextFrame();
            await this.startCamera();
        } catch {
            this.cameraError = 'The camera is not available. Upload a photo of the QR code instead.';
        }
    }

    nextFrame() {
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        return new Promise((resolve) => window.requestAnimationFrame(() => resolve()));
    }

    ensureJsQr() {
        if (!this.jsQrReady) this.jsQrReady = loadScript(this, JSQR);
        return this.jsQrReady;
    }

    async startCamera() {
        this.stopCamera();
        if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) throw new Error('no camera');
        this.stream = await navigator.mediaDevices.getUserMedia({
            video: { facingMode: { ideal: 'environment' }, width: { ideal: 1280 }, height: { ideal: 720 } },
            audio: false
        });
        const video = this.refs.video;
        video.srcObject = this.stream;
        video.setAttribute('playsinline', 'true');
        await video.play();
        this.scanFrames();
    }

    scanFrames() {
        const video = this.refs.video;
        const canvas = this.refs.canvas;
        if (!video || !canvas || !this.stream) return;
        const tick = () => {
            if (!this.stream || this.detected) return;
            if (video.readyState >= 2 && video.videoWidth) {
                canvas.width = video.videoWidth;
                canvas.height = video.videoHeight;
                const ctx = canvas.getContext('2d', { willReadFrequently: true });
                ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
                const img = ctx.getImageData(0, 0, canvas.width, canvas.height);
                const found = window.jsQR(img.data, img.width, img.height, { inversionAttempts: 'dontInvert' });
                if (found && found.data) {
                    if (window.navigator.vibrate) window.navigator.vibrate(80);
                    this.emit(found.data);
                    return;
                }
            }
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            this.frameHandle = window.requestAnimationFrame(tick);
        };
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.frameHandle = window.requestAnimationFrame(tick);
    }

    stopCamera() {
        if (this.frameHandle) window.cancelAnimationFrame(this.frameHandle);
        this.frameHandle = undefined;
        if (this.stream) this.stream.getTracks().forEach((t) => t.stop());
        this.stream = undefined;
    }

    chooseFile() {
        this.refs.file.click();
    }

    async handleFile(event) {
        const file = event.target.files && event.target.files[0];
        event.target.value = '';
        if (!file) return;
        if (file.size > MAX_UPLOAD_BYTES) {
            this.cameraError = 'The image is too large (max 10 MB).';
            return;
        }
        try {
            await this.ensureJsQr();
            const code = await this.decodeImage(file);
            if (!code) {
                this.cameraError = 'No QR code found in the image.';
                return;
            }
            this.emit(code);
        } catch {
            this.cameraError = 'No QR code found in the image.';
        }
    }

    decodeImage(file) {
        return new Promise((resolve, reject) => {
            const url = URL.createObjectURL(file);
            const img = new Image();
            img.onload = () => {
                const scale = Math.min(1, MAX_UPLOAD_SIDE / Math.max(img.width, img.height));
                const canvas = this.refs.canvas;
                canvas.width = Math.round(img.width * scale);
                canvas.height = Math.round(img.height * scale);
                const ctx = canvas.getContext('2d', { willReadFrequently: true });
                ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
                const data = ctx.getImageData(0, 0, canvas.width, canvas.height);
                URL.revokeObjectURL(url);
                const found = window.jsQR(data.data, data.width, data.height, { inversionAttempts: 'attemptBoth' });
                resolve(found ? found.data : null);
            };
            img.onerror = () => { URL.revokeObjectURL(url); reject(new Error('image')); };
            img.src = url;
        });
    }

    /** One detected code per scan session; a new session gets a new scan id. */
    emit(text) {
        if (!text || this.detected) return;
        this.detected = true;
        this.stopCamera();
        this.dispatchEvent(new CustomEvent('code', { detail: { text, scanId: this.scanId } }));
    }

    /** Parent: scan the next customer. */
    @api
    restart() {
        this.scanId = this.newScanId();
        this.detected = false;
        this.cameraError = undefined;
        this.start();
    }

    handleClose() {
        this.stopCamera();
        this.dispatchEvent(new CustomEvent('close'));
    }
}