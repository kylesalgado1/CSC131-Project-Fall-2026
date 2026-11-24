// Expo replaces EXPO_PUBLIC_* with their values when it bundles the app. This
// declares just that, instead of pulling Node's types into the app.
declare const process: {
  env: {
    EXPO_PUBLIC_API_URL?: string;
    /** The Supabase project, such as https://<ref>.supabase.co. */
    EXPO_PUBLIC_SUPABASE_URL?: string;
    /** The project's publishable (anon) key. Safe to ship in the app. */
    EXPO_PUBLIC_SUPABASE_KEY?: string;
  };
};
