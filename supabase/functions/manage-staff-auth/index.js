import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-supabase-api-version, x-supabase-client-platform, x-supabase-client-platform-version, x-supabase-client-runtime, x-supabase-client-runtime-version",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed." }, 405);
  }

  const authorization = req.headers.get("Authorization");
  if (!authorization || !authorization.startsWith("Bearer ")) {
    return jsonResponse({ error: "Administrator sign-in is required." }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");

  function readDefaultKey(variable, legacyVariable) {
    const namedKeys = Deno.env.get(variable);
    if (namedKeys) {
      try {
        const parsed = JSON.parse(namedKeys);
        if (typeof parsed.default === "string") return parsed.default;
      } catch (_error) {
        // Fall back to the legacy environment variable when available.
      }
    }
    return Deno.env.get(legacyVariable);
  }

  const publishableKey = readDefaultKey("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const secretKey = readDefaultKey("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");

  if (!supabaseUrl || !publishableKey || !secretKey) {
    return jsonResponse({
      error: "The staff authentication function is missing its server configuration.",
    }, 500);
  }

  const caller = createClient(supabaseUrl, publishableKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const admin = createClient(supabaseUrl, secretKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    const { data: authData, error: authError } = await caller.auth.getUser();

    if (authError || !authData.user) {
      return jsonResponse({
        error: "Your administrator session is invalid. Sign in again.",
      }, 401);
    }

    const { data: actor, error: actorError } = await admin
      .from("users")
      .select("role,is_active")
      .eq("id", authData.user.id)
      .maybeSingle();

    if (actorError || actor?.role !== "admin" || actor?.is_active !== true) {
      return jsonResponse({ error: "Active administrator access is required." }, 403);
    }

    let input;
    try {
      input = await req.json();
    } catch (_error) {
      return jsonResponse({ error: "The request body is invalid." }, 400);
    }

    if (!input || typeof input !== "object" || Array.isArray(input)) {
      return jsonResponse({ error: "The request body is invalid." }, 400);
    }

    const userId = typeof input.user_id === "string" ? input.user_id : "";
    const isActive = input.is_active;
    const reason = typeof input.reason === "string" ? input.reason.trim() : "";

    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(userId)) {
      return jsonResponse({ error: "Select a valid staff account." }, 400);
    }

    if (typeof isActive !== "boolean") {
      return jsonResponse({ error: "Select suspend or reactivate." }, 400);
    }

    if (reason.length < 3 || reason.length > 500) {
      return jsonResponse({
        error: "Enter a reason between 3 and 500 characters.",
      }, 400);
    }

    const { data: target, error: targetError } = await admin
      .from("users")
      .select("role,is_active")
      .eq("id", userId)
      .maybeSingle();

    const allowedRoles = ["merchant_owner", "merchant_staff", "driver"];

    if (targetError || !target || !allowedRoles.includes(target.role)) {
      return jsonResponse({
        error: "The selected account is not an eligible merchant or driver account.",
      }, 404);
    }

    if (target.is_active === isActive) {
      return jsonResponse({
        error: "This account already has the requested status. Refresh the staff list.",
      }, 409);
    }

    // Update Supabase Auth first. If the application database update fails,
    // reverse the Auth change so the two account states remain aligned.
    const { error: authUpdateError } = await admin.auth.admin.updateUserById(userId, {
      ban_duration: isActive ? "none" : "876000h",
    });

    if (authUpdateError) {
      return jsonResponse({
        error: "Supabase Authentication could not update this account: " + authUpdateError.message,
      }, 502);
    }

    const { data: statusData, error: statusError } = await caller.rpc(
      "admin_set_staff_account_status",
      {
        p_user_id: userId,
        p_is_active: isActive,
        p_reason: reason,
      },
    );

    if (statusError) {
      const { error: rollbackError } = await admin.auth.admin.updateUserById(userId, {
        ban_duration: isActive ? "876000h" : "none",
      });

      if (rollbackError) {
        return jsonResponse({
          error: "The Dash Express account update failed, and Supabase could not reverse the Authentication change. Do not retry yet. Contact technical support. Details: " +
            statusError.message + "; rollback: " + rollbackError.message,
        }, 500);
      }

      return jsonResponse({ error: statusError.message }, 400);
    }

    return jsonResponse({
      success: true,
      user_id: userId,
      is_active: isActive,
      message: isActive
        ? "Account reactivated in Supabase Authentication and Dash Express. Drivers remain offline. Merchant stores remain closed and unpublished until reviewed."
        : "Account suspended in Supabase Authentication and Dash Express. New sign-ins and staff portal access are blocked.",
      application_status: statusData,
    });
  } catch (error) {
    return jsonResponse({
      error: error instanceof Error ? error.message : "Unexpected server error.",
    }, 500);
  }
});
