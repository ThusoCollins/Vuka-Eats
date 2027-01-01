import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { createDeliveryQuoteService } from "../../../src/modules/delivery-pricing/delivery-quote-service.js";
import { createOsrmRoutingAdapter } from "../../../src/modules/delivery-pricing/routing-adapter.js";
import { createHeiGITRoutingAdapter } from "../../../src/modules/delivery-pricing/heigit-routing-adapter.js";
import { isWithinDeliveryRadius } from "../../../src/modules/locations/location-domain.js";

class HttpError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, message: string, code = "DELIVERY_CHECKOUT_FAILED") {
    super(message);
    this.status = status;
    this.code = code;
  }
}

const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
const routingBaseUrl = Deno.env.get("OSRM_ROUTING_BASE_URL") ?? "";
const heigitApiKey = Deno.env.get("HEIGIT_API_KEY") ?? "";
const heigitRoutingUrl = Deno.env.get("HEIGIT_ROUTING_URL")
  ?? "https://api.heigit.org/openrouteservice/v2/directions/driving-car";
const routingProvider = (Deno.env.get("ROUTING_PROVIDER")
  ?? (heigitApiKey ? "heigit" : routingBaseUrl ? "osrm" : "")).toLowerCase();
const rateLimitSecret = Deno.env.get("DASH_EXPRESS_RATE_LIMIT_SECRET") ?? "";

if (!supabaseUrl || !serviceRoleKey || !rateLimitSecret) {
  throw new Error("Supabase server environment is not configured.");
}

const admin = createClient(supabaseUrl, serviceRoleKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const defaultAllowedOrigins = [
  "https://thusocollins.github.io",
  "http://localhost:5173",
  "http://127.0.0.1:5173",
];
const configuredAllowedOrigins = (Deno.env.get("DASH_EXPRESS_ALLOWED_ORIGINS") ?? "")
  .split(",")
  .map((value) => value.trim())
  .filter(Boolean);
const allowedOrigins = new Set([
  ...defaultAllowedOrigins,
  ...configuredAllowedOrigins,
]);

function corsHeaders(origin: string | null): Record<string, string> {
  const selectedOrigin = origin && allowedOrigins.has(origin)
    ? origin
    : defaultAllowedOrigins[0];
  return {
    "Access-Control-Allow-Origin": selectedOrigin,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

function jsonResponse(
  body: Record<string, unknown>,
  status: number,
  headers: Record<string, string>,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...headers, "Content-Type": "application/json; charset=utf-8" },
  });
}

function isUuid(value: unknown): value is string {
  return typeof value === "string"
    && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

function isGuestToken(value: unknown): value is string {
  return typeof value === "string" && /^[0-9a-f]{64}$/.test(value);
}

function randomGuestToken(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

const rateLimitHmacKey = crypto.subtle.importKey(
  "raw",
  new TextEncoder().encode(rateLimitSecret),
  { name: "HMAC", hash: "SHA-256" },
  false,
  ["sign"],
);

async function checkoutRateLimitHash(value: string): Promise<string> {
  const key = await rateLimitHmacKey;
  const digest = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value));
  return [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function getClientNetworkKey(request: Request): string {
  const forwarded = request.headers.get("x-forwarded-for");
  const candidate = request.headers.get("cf-connecting-ip")
    ?? request.headers.get("x-real-ip")
    ?? (forwarded ? forwarded.split(",").at(-1)?.trim() : null)
    ?? "unknown";
  return candidate.slice(0, 128);
}

async function consumeCheckoutRateLimit(
  key: string,
  limit: number,
  windowSeconds = 60,
): Promise<void> {
  const keyHash = await checkoutRateLimitHash(key);
  const { data, error } = await admin.rpc("consume_checkout_rate_limit", {
    p_key_hash: keyHash,
    p_limit: limit,
    p_window_seconds: windowSeconds,
  });
  if (error) throw error;
  if (data !== true) {
    throw new HttpError(429, "Too many checkout requests. Wait before trying again.", "RATE_LIMITED");
  }
}

async function resolveActor(
  request: Request,
  body: Record<string, any>,
  action: "quote" | "place_order",
): Promise<{ actor: { userId?: string; guestSessionId?: string }; guestCheckoutToken?: string }> {
  const authorization = request.headers.get("authorization") ?? "";
  const bearer = authorization.match(/^Bearer\s+(.+)$/i)?.[1] ?? "";

  if (bearer && bearer !== anonKey) {
    const { data, error } = await admin.auth.getUser(bearer);
    if (error || !data.user) {
      throw new HttpError(401, "Your sign-in session is invalid. Sign in again.", "AUTH_REQUIRED");
    }
    return { actor: { userId: data.user.id } };
  }

  if (action === "place_order") {
    if (!isGuestToken(body.guestCheckoutToken)) {
      throw new HttpError(401, "Your guest checkout session has expired. Request a new delivery quote.", "GUEST_SESSION_REQUIRED");
    }
    const tokenHash = await sha256Hex(body.guestCheckoutToken);
    const { data, error } = await admin.rpc("resolve_guest_checkout_session", {
      p_token_hash: tokenHash,
    });
    if (error || !isUuid(data)) {
      throw new HttpError(401, "Your guest checkout session has expired. Request a new delivery quote.", "GUEST_SESSION_EXPIRED");
    }
    return { actor: { guestSessionId: data }, guestCheckoutToken: body.guestCheckoutToken };
  }

  let guestCheckoutToken = isGuestToken(body.guestCheckoutToken)
    ? body.guestCheckoutToken
    : randomGuestToken();
  let guestSessionId: string | null = null;

  if (isGuestToken(body.guestCheckoutToken)) {
    const tokenHash = await sha256Hex(guestCheckoutToken);
    const { data, error } = await admin.rpc("resolve_guest_checkout_session", {
      p_token_hash: tokenHash,
    });
    if (!error && isUuid(data)) guestSessionId = data;
  }

  if (!guestSessionId) {
    const tokenHash = await sha256Hex(guestCheckoutToken);
    const { data, error } = await admin.rpc("create_guest_checkout_session", {
      p_token_hash: tokenHash,
    });
    if (error || !isUuid(data)) {
      throw new HttpError(503, "Guest checkout is temporarily unavailable. Please try again.", "GUEST_SESSION_CREATE_FAILED");
    }
    guestSessionId = data;
  }

  return {
    actor: { guestSessionId },
    guestCheckoutToken,
  };
}

function normalizePricingPolicy(value: any) {
  if (!value || typeof value !== "object") {
    throw new HttpError(503, "Distance delivery pricing has not been configured yet.", "PRICING_POLICY_UNAVAILABLE");
  }
  const policy = {
    version: String(value.version ?? ""),
    baseFeeCents: Number(value.baseFeeCents),
    perKmRateCents: Number(value.perKmRateCents),
    minimumFeeCents: Number(value.minimumFeeCents),
    maximumFeeCents: value.maximumFeeCents === null ? null : Number(value.maximumFeeCents),
    billingIncrementMeters: Number(value.billingIncrementMeters),
    serviceFeeCents: Number(value.serviceFeeCents),
  };
  if (!policy.version
      || !Number.isSafeInteger(policy.baseFeeCents)
      || !Number.isSafeInteger(policy.perKmRateCents)
      || !Number.isSafeInteger(policy.minimumFeeCents)
      || (policy.maximumFeeCents !== null && !Number.isSafeInteger(policy.maximumFeeCents))
      || !Number.isSafeInteger(policy.billingIncrementMeters)
      || policy.serviceFeeCents !== 1000) {
    throw new HttpError(503, "The active distance delivery pricing policy is invalid.", "PRICING_POLICY_INVALID");
  }
  return Object.freeze(policy);
}

function createRepository() {
  return {
    async insertQuote({ record, actor, context }: any) {
      const pickupSnapshot = {
        latitude: context.origin.latitude,
        longitude: context.origin.longitude,
        verifiedAt: context.store.pickupLocationVerifiedAt,
        locationVersion: context.store.pickupLocationVersion,
        addressSnapshot: context.store.pickupLocationAddressSnapshot,
        verificationReference: context.store.pickupLocationVerificationReference,
      };
      const basketSnapshot = context.basket.items.map((item: any) => ({
        productId: item.productId,
        productName: item.productName,
        unitPriceCents: item.unitPriceCents,
        quantity: item.quantity,
        selectedOptions: item.selectedOptions,
      }));
      const p_record = {
        quoteId: record.quoteId,
        ownerUserId: actor.userId ?? null,
        guestCheckoutSessionId: actor.guestSessionId ?? null,
        storeId: context.store.id,
        deliveryArea: context.destination.deliveryArea,
        destinationSnapshot: record.destinationSnapshot,
        pickupSnapshot,
        basketSnapshot,
        destinationFingerprint: record.destinationFingerprint,
        basketFingerprint: record.basketFingerprint,
        pricingPolicyVersion: record.pricingPolicyVersion,
        routeProvider: record.quote.routeProvider,
        routeDistanceMeters: record.quote.routeDistanceMeters,
        routeDurationSeconds: record.quote.routeDurationSeconds,
        subtotalCents: record.quote.subtotalCents,
        deliveryFeeCents: record.quote.deliveryFeeCents,
        serviceFeeCents: record.quote.serviceFeeCents,
        totalCents: record.quote.totalCents,
        issuedAt: new Date(record.issuedAtMs).toISOString(),
        expiresAt: new Date(record.expiresAtMs).toISOString(),
      };
      const { error } = await admin.rpc("persist_distance_delivery_quote", { p_record });
      if (error) throw error;
    },

    async getQuote({ quoteId, actor }: any) {
      const { data, error } = await admin.rpc("get_distance_delivery_quote", {
        p_quote_id: quoteId,
        p_owner_user_id: actor.userId ?? null,
        p_guest_checkout_session_id: actor.guestSessionId ?? null,
      });
      if (error) {
        if (error.message?.includes("DASH_DELIVERY_QUOTE_NOT_FOUND")) return null;
        throw error;
      }
      if (!data) return null;
      return {
        quoteId: data.quoteId,
        storeId: data.storeId,
        destinationFingerprint: data.destinationFingerprint,
        basketFingerprint: data.basketFingerprint,
        pricingPolicyVersion: data.pricingPolicyVersion,
        issuedAtMs: Date.parse(data.issuedAt),
        expiresAtMs: Date.parse(data.expiresAt),
        destinationSnapshot: data.destinationSnapshot,
        basketSnapshot: data.basketSnapshot,
        quote: data.quote,
      };
    },

    async consumeQuoteAndPlaceOrder({ quoteId, actor, context }: any) {
      const { data, error } = await admin.rpc("place_distance_priced_eft_order", {
        p_quote_id: quoteId,
        p_actor_user_id: actor.userId ?? null,
        p_guest_checkout_session_id: actor.guestSessionId ?? null,
        p_customer_name: context.destination.recipientName,
        p_customer_phone: context.destination.phone,
        p_customer_email: context.destination.email ?? null,
        p_delivery_instructions: context.destination.deliveryInstructions ?? null,
        p_customer_note: context.customerNote ?? null,
      });
      if (error) throw error;
      return data;
    },
  };
}

function createConfiguredRoutingAdapter() {
  if (routingProvider === "heigit" && heigitApiKey) {
    return createHeiGITRoutingAdapter({
      apiKey: heigitApiKey,
      baseUrl: heigitRoutingUrl,
    });
  }
  if (routingProvider === "osrm" && routingBaseUrl) {
    return createOsrmRoutingAdapter({ baseUrl: routingBaseUrl });
  }
  return null;
}

async function createService(body: Record<string, any>, actor: any, action: "quote" | "place_order") {
  const configuredRoutingAdapter = createConfiguredRoutingAdapter();
  if (action === "quote" && !configuredRoutingAdapter) {
    throw new HttpError(503, "Road-distance routing is not configured. Please try again later.", "ROUTING_UNAVAILABLE");
  }

  const routingAdapter = configuredRoutingAdapter ?? {
    provider: "unavailable",
    async getDrivingRoute() {
      throw new HttpError(503, "Road-distance routing is unavailable. Request a new quote later.", "ROUTING_UNAVAILABLE");
    },
  };

  const { data: policyData, error: policyError } = await admin.rpc("get_active_delivery_pricing_policy");
  if (policyError) throw policyError;
  const pricingPolicy = normalizePricingPolicy(policyData);

  return createDeliveryQuoteService({
    routingAdapter,
    pricingPolicy,
    repository: createRepository(),

    async loadStore({ storeId }: any) {
      const { data: store, error } = await admin
        .from("stores")
        .select("id,merchant_id,name,is_published,is_open,publication_review_status,delivery_radius_km,merchants!inner(verification_status)")
        .eq("id", storeId)
        .maybeSingle();
      if (error) throw error;
      if (!store) return null;

      const merchant = Array.isArray(store.merchants) ? store.merchants[0] : store.merchants;
      const { data: verifiedLocation, error: locationError } = await admin.rpc(
        "get_verified_store_location",
        { p_store_id: storeId },
      );
      if (locationError) throw locationError;

      const verified = verifiedLocation && typeof verifiedLocation === "object";
      return {
        id: store.id,
        name: store.name,
        isOrderable: store.is_published === true
          && store.is_open === true
          && store.publication_review_status === "approved"
          && merchant?.verification_status === "approved"
          && verified,
        deliveryRadiusKm: Number(store.delivery_radius_km),
        pickupPoint: verified
          ? { latitude: Number(verifiedLocation.latitude), longitude: Number(verifiedLocation.longitude) }
          : null,
        pickupLocationVerifiedAt: verified ? verifiedLocation.verifiedAt : null,
        pickupLocationVersion: verified ? Number(verifiedLocation.locationVersion) : null,
        pickupLocationAddressSnapshot: verified ? verifiedLocation.addressSnapshot : null,
        pickupLocationVerificationReference: verified ? verifiedLocation.verificationReference : null,
      };
    },

    async loadDestination({ actor: currentActor, addressId, confirmation }: any) {
      let savedAddress: any = null;
      if (addressId) {
        if (!currentActor.userId) throw new HttpError(403, "Guest checkout cannot use a saved customer address.");
        const { data, error } = await admin
          .from("customer_addresses")
          .select("id,user_id,recipient_name,phone,address_line,suburb,city,province,postal_code,latitude,longitude,delivery_instructions")
          .eq("id", addressId)
          .eq("user_id", currentActor.userId)
          .maybeSingle();
        if (error) throw error;
        if (!data) throw new HttpError(404, "The selected saved delivery address could not be found.");
        savedAddress = data;
      }

      const submitted = body.destination && typeof body.destination === "object"
        ? body.destination
        : {};
      const value = (key: string, savedKey = key) => submitted[key] ?? savedAddress?.[savedKey] ?? null;
      const addressLine = String(value("addressLine", "address_line") ?? "").trim();
      const suburb = String(value("suburb") ?? "").trim();
      const city = String(value("city") ?? "").trim();
      const province = String(value("province") ?? "").trim();
      const postalCode = String(value("postalCode", "postal_code") ?? "").trim();
      const deliveryArea = String(value("deliveryArea") ?? "").trim();
      const rawLatitude = value("latitude");
      const rawLongitude = value("longitude");
      const latitude = rawLatitude === null || rawLatitude === undefined || rawLatitude === ""
        ? Number.NaN
        : Number(rawLatitude);
      const longitude = rawLongitude === null || rawLongitude === undefined || rawLongitude === ""
        ? Number.NaN
        : Number(rawLongitude);
      if (addressLine.length < 5 || addressLine.length > 300) {
        throw new HttpError(400, "Enter at least 5 characters for the delivery location. Use a street, nearby landmark or clear directions.");
      }
      if (!deliveryArea) {
        throw new HttpError(400, "Select your delivery area.");
      }
      if (!Number.isFinite(latitude) || latitude < -90 || latitude > 90
          || !Number.isFinite(longitude) || longitude < -180 || longitude > 180) {
        throw new HttpError(400, "Set and confirm a valid delivery map pin.");
      }
      const canonicalAddress = [addressLine, suburb, city, province, postalCode, deliveryArea]
        .filter(Boolean)
        .join(", ");

      return {
        id: addressId ?? savedAddress?.id ?? null,
        isConfirmed: confirmation?.confirmed === true,
        confirmedAt: confirmation?.confirmedAt ?? new Date().toISOString(),
        canonicalAddress,
        addressLine,
        suburb: suburb || null,
        city: city || null,
        province: province || null,
        postalCode: postalCode || null,
        deliveryArea,
        point: { latitude, longitude },
        recipientName: String(value("recipientName", "recipient_name") ?? "").trim(),
        phone: String(value("phone") ?? "").trim(),
        email: String(value("email") ?? "").trim() || null,
        deliveryInstructions: String(value("deliveryInstructions", "delivery_instructions") ?? "").trim() || null,
      };
    },

    async loadPricedBasket({ items, storeId }: any) {
      if (!Array.isArray(items) || items.length < 1 || items.length > 30) {
        throw new HttpError(400, "Your basket must contain between 1 and 30 items.");
      }
      const productIds = items.map((item: any) => item.productId);
      if (productIds.some((id: unknown) => !isUuid(id)) || new Set(productIds).size !== productIds.length) {
        throw new HttpError(400, "Your basket contains invalid or duplicate products.");
      }

      const { data, error } = await admin
        .from("products")
        .select("id,store_id,name,price_cents,stock_quantity,is_available")
        .in("id", productIds);
      if (error) throw error;
      const byId = new Map((data ?? []).map((product: any) => [product.id, product]));
      return items.map((item: any) => {
        const product = byId.get(item.productId);
        return {
          productId: item.productId,
          productName: product?.name ?? null,
          selectedOptions: Array.isArray(item.selectedOptions) ? item.selectedOptions : [],
          storeId: product?.store_id ?? null,
          isAvailable: product?.is_available === true,
          unitPriceCents: product ? Number(product.price_cents) : null,
          stockQuantity: product?.stock_quantity ?? null,
        };
      });
    },

    async assertServiceable({ store, destination, origin, destinationPoint }: any) {
      if (!isWithinDeliveryRadius(origin, destinationPoint, store.deliveryRadiusKm)) {
        throw new HttpError(409, "The delivery address is outside this store’s approved delivery radius.");
      }
      if (!destination.deliveryArea) {
        throw new HttpError(400, "Select your delivery area before requesting a quote.");
      }
      const { data: areaId, error: resolveError } = await admin.rpc("resolve_delivery_area_fee_id", {
        p_area: destination.deliveryArea,
      });
      if (resolveError) throw resolveError;
      if (!isUuid(areaId)) {
        throw new HttpError(409, "The selected delivery area is not recognised.");
      }

      const { data: area, error: areaError } = await admin
        .from("delivery_area_fees")
        .select("id")
        .eq("id", areaId)
        .eq("is_active", true)
        .maybeSingle();
      if (areaError) throw areaError;
      if (!area) throw new HttpError(409, "The selected delivery area is not active.");

      const { data: serviceArea, error: serviceAreaError } = await admin
        .from("store_service_areas")
        .select("id")
        .eq("store_id", store.id)
        .eq("delivery_area_fee_id", areaId)
        .eq("status", "active")
        .maybeSingle();
      if (serviceAreaError) throw serviceAreaError;
      if (!serviceArea) {
        throw new HttpError(409, "This store is not approved to deliver to the selected area.");
      }

      const { data: exclusion, error: exclusionError } = await admin
        .from("store_delivery_area_exclusions")
        .select("id")
        .eq("store_id", store.id)
        .eq("delivery_area_fee_id", areaId)
        .maybeSingle();
      if (exclusionError) throw exclusionError;
      if (exclusion) {
        throw new HttpError(409, "This store cannot deliver to the selected area.");
      }
    },
  });
}

Deno.serve(async (request: Request) => {
  const origin = request.headers.get("origin");
  const headers = corsHeaders(origin);

  if (origin && !allowedOrigins.has(origin)) {
    return jsonResponse({ error: "Origin is not allowed." }, 403, headers);
  }
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers });
  }
  if (request.method !== "POST") {
    return jsonResponse({ error: "Method not allowed." }, 405, headers);
  }

  try {
    const contentLength = Number(request.headers.get("content-length") ?? 0);
    if (contentLength > 65536) {
      throw new HttpError(413, "The checkout request is too large.", "REQUEST_TOO_LARGE");
    }
    const rawBody = await request.text();
    if (new TextEncoder().encode(rawBody).byteLength > 65536) {
      throw new HttpError(413, "The checkout request is too large.", "REQUEST_TOO_LARGE");
    }
    let body: Record<string, any>;
    try {
      body = JSON.parse(rawBody);
    } catch {
      throw new HttpError(400, "A valid JSON checkout request is required.");
    }
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      throw new HttpError(400, "A valid checkout request is required.");
    }
    const action = body.action;
    if (action !== "quote" && action !== "place_order") {
      throw new HttpError(400, "Unsupported checkout action.");
    }
    if (!isUuid(body.storeId)) {
      throw new HttpError(400, "A valid store is required.");
    }

    const networkKey = getClientNetworkKey(request);
    await consumeCheckoutRateLimit(`network:${networkKey}:${action}`, action === "quote" ? 20 : 5);

    const { actor, guestCheckoutToken } = await resolveActor(request, body, action);
    const actorKey = actor.userId ?? actor.guestSessionId;
    await consumeCheckoutRateLimit(`actor:${actorKey}:${action}`, action === "quote" ? 12 : 4);
    const service = await createService(body, actor, action);
    const commonInput = {
      actor,
      storeId: body.storeId,
      addressId: body.addressId ?? null,
      destinationConfirmation: action === "quote"
        ? { confirmed: true, confirmedAt: new Date().toISOString() }
        : { confirmed: true },
      items: body.items,
      customerNote: body.customerNote ?? null,
    };

    if (action === "quote") {
      const quote = await service.quote(commonInput);
      return jsonResponse({
        ...quote,
        ...(guestCheckoutToken ? { guestCheckoutToken } : {}),
      }, 200, headers);
    }

    if (!isUuid(body.quoteId)) {
      throw new HttpError(400, "A valid delivery quote is required.");
    }
    const order = await service.placeOrder({ ...commonInput, quoteId: body.quoteId });
    return jsonResponse(order, 200, headers);
  } catch (error: any) {
    const message = String(error?.message ?? "Delivery checkout failed.");
    const code = String(error?.code ?? "DELIVERY_CHECKOUT_FAILED");
    const status = error instanceof HttpError
      ? error.status
      : code === "QUOTE_EXPIRED" || code === "QUOTE_CONTEXT_CHANGED" || /expired|changed|different checkout session/i.test(message)
      ? 409
      : code === "DASH_DELIVERY_QUOTE_NOT_FOUND"
      ? 404
      : code === "DASH_CUSTOMER_ACCOUNT_REQUIRED"
      ? 403
      : 400;
    return jsonResponse({ error: message, code }, status, headers);
  }
});
