<noscript>Enable JavaScript to calculate locally, or use the formulas below.</noscript>
<section class="calculator" id="renewal">
  <h2>Certificate renewal reminder</h2>
  <p>Enter the UTC time printed by OpenSSL. For example, 12:00 GMT is 12:00 UTC.</p>
  <div class="fields">
    <label>Expiry in UTC<input id="expiry" type="datetime-local" min="1970-01-01T00:00" max="9999-12-31T23:59" required></label>
    <label>Days before expiry<input id="lead" type="number" required min="0" max="365" value="30"></label>
  </div>
  <button class="btn primary" type="button">Calculate reminder</button>
  <output for="expiry lead" aria-live="polite"></output>
</section>
<section class="calculator" id="pressure">
  <h2>Linux load per CPU</h2>
  <p>Try the example or enter the values from <code>uptime</code> and <code>getconf _NPROCESSORS_ONLN</code>.</p>
  <div class="fields">
    <label>Online CPUs<input id="cpus" type="number" min="1" max="1048576" value="4" required></label>
    <label>1-minute load<input id="one" type="number" min="0" max="1000000000" step="any" value="5" required></label>
    <label>5-minute load<input id="five" type="number" min="0" max="1000000000" step="any" value="3.6" required></label>
    <label>15-minute load<input id="fifteen" type="number" min="0" max="1000000000" step="any" value="2" required></label>
  </div>
  <button class="btn primary" type="button">Calculate load</button>
  <output for="cpus one five fifteen" aria-live="polite"></output>
</section>
<script defer src="calculators.js"></script>
