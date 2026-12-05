/**
 * The page Supabase opens after someone taps the link in a confirmation
 * email (set it as the project's Site URL). The email is confirmed before
 * the browser gets here, so all this page does is say so and send the person
 * back to the app.
 *
 * Supabase puts the result after "#": either a new session's tokens or an
 * error such as an expired link. That part never reaches the server. The
 * script only reads whether it is an error, then wipes it from the address
 * bar so the tokens do not linger in the browser's history.
 */
export const CONFIRMED_PAGE = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Wait It Out</title>
<style>
  :root {
    --background: #f5f6f8; --card: #ffffff; --text: #171a20;
    --muted: #5a6572; --border: #e3e5e9; --accent: #2563eb; --bad: #b42318;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --background: #0c0f13; --card: #171b21; --text: #f1f4f8;
      --muted: #9ca6b2; --border: #2a3038; --accent: #5b93ff; --bad: #f87171;
    }
  }
  body {
    margin: 0; min-height: 100vh; display: flex; align-items: center;
    justify-content: center; padding: 16px; box-sizing: border-box;
    background: var(--background); color: var(--text);
    font: 16px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
  }
  main {
    max-width: 420px; width: 100%; background: var(--card);
    border: 1px solid var(--border); border-radius: 16px; padding: 24px;
  }
  .mark {
    width: 44px; height: 44px; border-radius: 12px; background: var(--accent);
    color: var(--card); font-weight: 800; font-size: 22px;
    display: flex; align-items: center; justify-content: center;
  }
  h1 { font-size: 24px; margin: 16px 0 6px; letter-spacing: -0.3px; }
  p { margin: 0 0 10px; color: var(--muted); }
  .failed h1 { color: var(--bad); }
  [hidden] { display: none; }
</style>
</head>
<body>
<main>
  <div class="mark" aria-hidden="true">W</div>
  <section id="ok">
    <h1>Your email is confirmed</h1>
    <p>Go back to Wait It Out and sign in with your email and password.</p>
    <p>You can close this page.</p>
  </section>
  <section id="failed" class="failed" hidden>
    <h1>This link did not work</h1>
    <p id="reason">It may have expired, or it was already used.</p>
    <p>If you can already sign in, you are all set. If not, create your account again in the app to get a new email.</p>
  </section>
</main>
<script>
  (function () {
    var params = new URLSearchParams(
      location.hash.slice(1) || location.search.slice(1)
    );
    if (params.get('error') || params.get('error_code')) {
      document.getElementById('ok').hidden = true;
      document.getElementById('failed').hidden = false;
      if (params.get('error_code') !== 'otp_expired') {
        document.getElementById('reason').textContent =
          'Something went wrong with the confirmation.';
      }
    }
    if (location.hash || location.search) {
      history.replaceState(null, '', location.pathname);
    }
  })();
</script>
</body>
</html>
`;
