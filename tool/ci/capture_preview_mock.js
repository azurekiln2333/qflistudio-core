// Render the preview mock (preview/index.html) with Playwright/Chromium and
// capture the phone (.ph = 390x844) and desktop (.pc = 1360x860) reference
// mocks. Usage:
//   node capture_preview_mock.js <previewIndexHtmlPath> <outDir>
// Writes <outDir>/mock-phone-390x844.png and <outDir>/mock-desktop-1360x860.png.
const path = require('path');
const fs = require('fs');
const { pathToFileURL } = require('url');
const { chromium } = require('playwright');

async function main() {
  const preview = process.argv[2];
  const outDir = process.argv[3];
  if (!preview || !outDir) {
    console.error('usage: node capture_preview_mock.js <previewIndexHtmlPath> <outDir>');
    process.exit(2);
  }
  fs.mkdirSync(outDir, { recursive: true });
  const url = pathToFileURL(path.resolve(preview)).href;

  // Hide the preview page's own chrome (the header and the glass/solid toggle)
  // so only the device frame is captured. The toggle buttons would otherwise
  // float over the desktop frame's input field.
  const hideChrome = async (page) => {
    await page.addStyleTag({ content: '.hd, .pick { display: none !important; }' });
  };

  const browser = await chromium.launch();
  try {
    // Phone mock: the first .ph element (light home) is 390x844.
    const phonePage = await browser.newPage({ viewport: { width: 480, height: 960 }, deviceScaleFactor: 1 });
    await phonePage.goto(url, { waitUntil: 'networkidle' });
    await hideChrome(phonePage);
    await phonePage.waitForSelector('.ph', { timeout: 30000 });
    const ph = phonePage.locator('.ph').first();
    await ph.screenshot({ path: path.join(outDir, 'mock-phone-390x844.png') });
    await phonePage.close();

    // Desktop mock: the first .pc element (light) is 1360x860.
    const pcPage = await browser.newPage({ viewport: { width: 1440, height: 940 }, deviceScaleFactor: 1 });
    await pcPage.goto(url, { waitUntil: 'networkidle' });
    await hideChrome(pcPage);
    await pcPage.waitForSelector('.pc', { timeout: 30000 });
    const pc = pcPage.locator('.pc').first();
    await pc.screenshot({ path: path.join(outDir, 'mock-desktop-1360x860.png') });
    await pcPage.close();
  } finally {
    await browser.close();
  }
  console.log('mock captures written to', outDir);
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
