const SUPABASE_URL = "https://agcsxakvhsxwftrmemyz.supabase.co";

const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_bJztX0nP_DCN3GUqDHX9OA_aL856V68";

window.vukaSupabase = window.supabase.createClient(
    SUPABASE_URL,
    SUPABASE_PUBLISHABLE_KEY
);
