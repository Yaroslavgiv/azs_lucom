// The official adapter owns nonce, state, PKCE and token exchange.
// This bridge never serializes tokens into browser storage.
(() => {
  let keycloak;
  let init;
  let activeIssuer;

  const snapshot = () => {
    if (!keycloak?.authenticated || !keycloak.token || !keycloak.refreshToken ||
        !keycloak.idToken || !Number.isFinite(keycloak.tokenParsed?.exp)) {
      return null;
    }
    return JSON.stringify({
      accessToken: keycloak.token,
      refreshToken: keycloak.refreshToken,
      idToken: keycloak.idToken,
      expiresAt: keycloak.tokenParsed.exp * 1000,
    });
  };

  globalThis.azsIdentity = Object.freeze({
    async initialize(issuer) {
      if (window.location.protocol !== 'https:' || window.location.pathname !== '/') {
        throw new Error('Exact HTTPS web root required');
      }
      const parsed = new URL(issuer);
      if (parsed.protocol !== 'https:' || parsed.username || parsed.password ||
          parsed.search || parsed.hash || !parsed.pathname.startsWith('/realms/')) {
        throw new Error('Invalid issuer');
      }
      if (activeIssuer && activeIssuer !== issuer) throw new Error('Issuer changed');
      activeIssuer = issuer;
      init ??= (async () => {
        const { default: Keycloak } = await import('./vendor/keycloak/keycloak.js');
        const realm = parsed.pathname.slice('/realms/'.length);
        if (!realm || realm.includes('/')) throw new Error('Invalid realm');
        keycloak = new Keycloak({ url: parsed.origin, realm, clientId: 'azs-web' });
        await keycloak.init({
          pkceMethod: 'S256', responseMode: 'fragment', checkLoginIframe: false,
          redirectUri: window.location.origin + '/',
        });
      })();
      await init;
      return snapshot();
    },
    async login() {
      if (!keycloak) throw new Error('Identity not initialized');
      // Web workstations use MFA; access token is also checked server-side.
      await keycloak.login({ prompt: 'login', acr: { values: ['2'], essential: true } });
      return null;
    },
    async refresh() {
      if (!keycloak?.authenticated) throw new Error('No session');
      await keycloak.updateToken(-1);
      return snapshot();
    },
    async logout() {
      if (keycloak?.authenticated) {
        await keycloak.logout({ redirectUri: window.location.origin + '/' });
      }
    },
    clear() {
      keycloak?.clearToken();
    },
  });
})();
