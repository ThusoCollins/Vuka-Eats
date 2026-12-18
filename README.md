# Local Market Driver Dashboard

A responsive front-end prototype for the Thohoyandou marketplace driver portal.

## Run locally

Keep `driver.html`, `driver.css`, and `driver.js` in the same folder. Open `driver.html` in a modern browser, or publish the files through GitHub Pages.

## Included in this prototype

- Driver availability toggle
- Sample delivery assignments
- Accept and decline controls
- Delivery progression: accepted, collected, on the way, delivered
- Delivery confirmation note
- Delivery history and estimated demo earnings
- Editable demo driver and vehicle profile
- Local browser persistence using localStorage

## Important limitations

This is a front-end demonstration. It does not authenticate drivers, assign real orders, verify a driver's identity, share live GPS location, process payments, or store proof of delivery on a server. Data is stored only in the browser on the device used for testing. The sample assignments and fees are fictional test data.

For integration, copy `driver.html`, `driver.css`, and `driver.js` into the root of the existing static website repository. The driver page will then be available at `/driver.html` on the deployed site. The existing customer and merchant files are not included in this package because they were not available in the current working session.
