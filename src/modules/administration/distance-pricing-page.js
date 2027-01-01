import { } from './admin-operations-service.js';

(function () {
  const db = window.vukaSupabase;
  const $ = (selector) => document.querySelector(selector);
  let stores = [];
  let activePolicy = null;

  function note(node, message, type) {
    node.textContent = message;
    node.className = 'distance-status' + (type ? ' ' + type : '');
  }

  function money(cents) {
    return 'R' + (Number(cents || 0) / 100).toFixed(2);
  }

  function randToCents(value, label) {
    const amount = Number(value);
    if (!Number.isFinite(amount) || amount < 0 || amount > 100000) {
      throw new Error(label + ' must be a valid amount between R0 and R100,000.');
    }
    return Math.round(amount * 100);
  }

  function renderPolicy(policy) {
    activePolicy = policy || null;
    const target = $('#activePolicy');
    if (!policy) {
      target.textContent = 'No active distance-pricing policy is configured.';
      return;
    }
    target.textContent = 'Active policy ' + policy.version + ': base ' + money(policy.baseFeeCents)
      + ', ' + money(policy.perKmRateCents) + ' per kilometre, minimum ' + money(policy.minimumFeeCents)
      + ', maximum ' + (policy.maximumFeeCents === null ? 'not set' : money(policy.maximumFeeCents))
      + ', billed in ' + Number(policy.billingIncrementMeters) + ' m increments. Fixed service fee: '
      + money(policy.serviceFeeCents) + '.';
    const form = $('#policyForm');
    form.elements.version.value = policy.version;
    form.elements.baseFee.value = (policy.baseFeeCents / 100).toFixed(2);
    form.elements.perKmRate.value = (policy.perKmRateCents / 100).toFixed(2);
    form.elements.minimumFee.value = (policy.minimumFeeCents / 100).toFixed(2);
    form.elements.maximumFee.value = policy.maximumFeeCents === null ? '' : (policy.maximumFeeCents / 100).toFixed(2);
    form.elements.billingIncrement.value = String(policy.billingIncrementMeters);
  }

  function renderStores() {
    const select = $('#storeSelect');
    select.innerHTML = '<option value="">Select a food business</option>' + stores.map((store) => {
      const verified = store.verifiedLocation && store.verifiedLocation.isActive;
      return '<option value="' + store.id + '">' + store.name + (verified ? ' — pickup verified' : ' — verification required') + '</option>';
    }).join('');
  }

  function selectStore() {
    const store = stores.find((item) => item.id === $('#storeSelect').value);
    const form = $('#locationForm');
    if (!store) {
      form.elements.latitude.value = '';
      form.elements.longitude.value = '';
      form.elements.address.value = '';
      form.elements.reference.value = '';
      $('#locationState').textContent = 'Select a store to review its coordinates.';
      return;
    }
    const verified = store.verifiedLocation && store.verifiedLocation.isActive ? store.verifiedLocation : null;
    const latitude = verified ? verified.latitude : store.legacyLatitude;
    const longitude = verified ? verified.longitude : store.legacyLongitude;
    form.elements.latitude.value = latitude === null || latitude === undefined ? '' : String(latitude);
    form.elements.longitude.value = longitude === null || longitude === undefined ? '' : String(longitude);
    form.elements.address.value = verified ? (verified.address || '') : '';
    form.elements.reference.value = verified ? (verified.verificationReference || '') : '';
    $('#locationState').textContent = verified
      ? 'Verified on ' + new Date(verified.verifiedAt).toLocaleString('en-ZA') + '. Version ' + verified.locationVersion
      : 'Not verified. Existing store coordinates are prefilled only as a reference. Review and correct them before saving.';
  }

  async function loadConfiguration() {
    const { data, error } = await db.rpc('admin_get_distance_checkout_configuration');
    if (error) throw error;
    stores = Array.isArray(data?.stores) ? data.stores : [];
    renderStores();
    renderPolicy(data?.pricingPolicy || null);
    selectStore();
  }

  async function checkAdmin(session) {
    if (!session) {
      $('#loginPanel').hidden = false;
      $('#dashboard').hidden = true;
      return;
    }
    const access = await window.vukaAdminAccess(session);
    if (!access.authorized) {
      $('#loginPanel').hidden = false;
      $('#dashboard').hidden = true;
      note($('#loginMessage'), access.reason === 'verification_error'
        ? 'Could not verify administrator access: ' + access.error.message
        : access.reason === 'not_admin'
          ? 'This account does not have administrator access.'
          : 'Your administrator session has expired. Please sign in again.', 'error');
      return;
    }
    $('#loginPanel').hidden = true;
    $('#dashboard').hidden = false;
    $('#adminIdentity').textContent = 'Signed in as ' + (access.profile.full_name || session.user.email) + ' (administrator)';
    try {
      await loadConfiguration();
    } catch (error) {
      note($('#locationMessage'), 'Could not load distance-checkout settings: ' + error.message, 'error');
    }
  }

  $('#loginForm').addEventListener('submit', async (event) => {
    event.preventDefault();
    const form = event.currentTarget;
    const button = form.querySelector('button');
    button.disabled = true;
    note($('#loginMessage'), 'Signing in...');
    const { data, error } = await db.auth.signInWithPassword({
      email: form.elements.email.value.trim(),
      password: form.elements.password.value,
    });
    button.disabled = false;
    if (error) {
      note($('#loginMessage'), error.message, 'error');
      return;
    }
    await checkAdmin(data.session);
  });

  $('#storeSelect').addEventListener('change', selectStore);

  $('#locationForm').addEventListener('submit', async (event) => {
    event.preventDefault();
    const form = event.currentTarget;
    const button = $('#verifyLocation');
    const store = stores.find((item) => item.id === form.elements.storeId.value);
    if (!store) {
      note($('#locationMessage'), 'Select a food business first.', 'error');
      return;
    }
    button.disabled = true;
    try {
      const latitude = Number(form.elements.latitude.value);
      const longitude = Number(form.elements.longitude.value);
      if (!Number.isFinite(latitude) || latitude < -90 || latitude > 90
          || !Number.isFinite(longitude) || longitude < -180 || longitude > 180) {
        throw new Error('Enter valid WGS84 latitude and longitude coordinates.');
      }
      const address = form.elements.address.value.trim();
      const reference = form.elements.reference.value.trim();
      if (address.length < 5 || reference.length < 3) {
        throw new Error('Enter the verified pickup address and explain how the location was checked.');
      }
      const { error } = await db.rpc('admin_set_verified_store_location', {
        p_store_id: store.id,
        p_latitude: latitude,
        p_longitude: longitude,
        p_address_snapshot: address,
        p_verification_reference: reference,
      });
      if (error) throw error;
      note($('#locationMessage'), 'Pickup location verified for ' + store.name + '. Distance quotes can now use this location.', 'success');
      await loadConfiguration();
      $('#storeSelect').value = store.id;
      selectStore();
    } catch (error) {
      note($('#locationMessage'), error.message, 'error');
    } finally {
      button.disabled = false;
    }
  });

  $('#policyForm').addEventListener('submit', async (event) => {
    event.preventDefault();
    const form = event.currentTarget;
    const button = $('#savePolicy');
    button.disabled = true;
    try {
      const version = form.elements.version.value.trim();
      if (version.length < 1 || version.length > 80) throw new Error('Enter a policy version between 1 and 80 characters.');
      const baseFee = randToCents(form.elements.baseFee.value, 'Base delivery fee');
      const perKmRate = randToCents(form.elements.perKmRate.value, 'Per-kilometre rate');
      const minimumFee = randToCents(form.elements.minimumFee.value, 'Minimum delivery fee');
      const maximumFee = form.elements.maximumFee.value.trim() === ''
        ? null
        : randToCents(form.elements.maximumFee.value, 'Maximum delivery fee');
      const increment = Number(form.elements.billingIncrement.value);
      if (!Number.isSafeInteger(increment) || increment < 1 || increment > 100000) {
        throw new Error('Billing increment must be a whole number between 1 and 100,000 metres.');
      }
      const { data, error } = await db.rpc('admin_set_delivery_pricing_policy', {
        p_version: version,
        p_base_fee_cents: baseFee,
        p_per_km_rate_cents: perKmRate,
        p_minimum_fee_cents: minimumFee,
        p_maximum_fee_cents: maximumFee,
        p_billing_increment_meters: increment,
      });
      if (error) throw error;
      renderPolicy({
        version: data.version,
        baseFeeCents: data.baseFeeCents,
        perKmRateCents: data.perKmRateCents,
        minimumFeeCents: data.minimumFeeCents,
        maximumFeeCents: data.maximumFeeCents,
        billingIncrementMeters: data.billingIncrementMeters,
        serviceFeeCents: data.serviceFeeCents,
      });
      note($('#policyMessage'), 'Distance-pricing policy ' + version + ' is now active for new quotes.', 'success');
    } catch (error) {
      note($('#policyMessage'), error.message, 'error');
    } finally {
      button.disabled = false;
    }
  });

  $('#signOut').addEventListener('click', async () => {
    await db.auth.signOut();
    location.reload();
  });

  if (!db) {
    note($('#loginMessage'), 'Supabase did not initialise. Check the client configuration.', 'error');
    return;
  }
  db.auth.getSession().then(({ data, error }) => {
    if (error) {
      $('#loginPanel').hidden = false;
      note($('#loginMessage'), error.message, 'error');
    } else {
      checkAdmin(data.session);
    }
  });
  db.auth.onAuthStateChange((_event, session) => setTimeout(() => checkAdmin(session), 0));
})();
