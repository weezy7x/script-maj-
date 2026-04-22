#!/bin/bash
# Patch checkout robustness for myflowers-shop.fr
# - In-app browser detection (Insta, FB, TikTok, Snapchat)
# - Auto-retry on checkout failure
# - Fallback button if redirect doesn't happen
# - Better error messages

set -e

FILE="delivery.js"

if [ ! -f "$FILE" ]; then
    echo "ERREUR: $FILE introuvable. Exécute ce script depuis /home/adminboutique/shopVPS/shop/"
    exit 1
fi

# Backup
sudo cp "$FILE" "${FILE}.bak.checkout.$(date +%Y%m%d_%H%M%S)"
echo "✓ Backup créé"

# Check syntax before
node -c "$FILE" && echo "✓ Syntaxe initiale OK"

# Use Python for the multi-line replacement (safer than sed for complex blocks)
sudo python3 << 'PYEOF'
import re

with open('delivery.js', 'r', encoding='utf-8') as f:
    content = f.read()

# OLD block to replace (the fragile checkout logic)
old_block = '''        if (typeof ShopifyIntegration !== 'undefined' && ShopifyIntegration.cart && ShopifyIntegration.cart.checkoutUrl) {
            try {
                const checkoutUrl = await ShopifyIntegration.getCheckoutUrlWithCustomOptions(note, deliveryInfo);
                
                if (checkoutUrl) {
                    // Delay to ensure Shopify checkout page is ready
                    await new Promise(resolve => setTimeout(resolve, 1500));
                    window.location.href = this.normalizeCheckoutUrl(checkoutUrl);
                } else {
                    this.hideCheckoutLoader();
                    window.location.href = this.normalizeCheckoutUrl(ShopifyIntegration.cart.checkoutUrl);
                }
            } catch (error) {
                console.error('Checkout error:', error);
                this.hideCheckoutLoader();
                this.showNotification('Erreur lors de la préparation du paiement. Veuillez réessayer.', 'error');
            }
        } else {'''

# NEW block: robust checkout with in-app detection, retry, fallback button
new_block = '''        if (typeof ShopifyIntegration !== 'undefined' && ShopifyIntegration.cart && ShopifyIntegration.cart.checkoutUrl) {
            // Detect in-app browsers (Instagram, Facebook, TikTok, Snapchat) which often break Shopify checkout
            const ua = navigator.userAgent || '';
            const isInAppBrowser = /Instagram|FBAN|FBAV|FB_IAB|FB4A|TikTok|musical_ly|BytedanceWebview|Snapchat/i.test(ua);

            // Try checkout creation up to 2 times (network glitches, slow API)
            let checkoutUrl = null;
            let lastError = null;
            for (let attempt = 1; attempt <= 2; attempt++) {
                try {
                    checkoutUrl = await ShopifyIntegration.getCheckoutUrlWithCustomOptions(note, deliveryInfo);
                    if (checkoutUrl && /^https?:\\/\\//i.test(checkoutUrl)) break;
                    checkoutUrl = null;
                } catch (error) {
                    lastError = error;
                    console.error('Checkout attempt ' + attempt + ' failed:', error);
                }
                if (attempt === 1) await new Promise(r => setTimeout(r, 800));
            }

            // Fallback to standard cart checkout if custom checkout failed
            if (!checkoutUrl) {
                checkoutUrl = this.normalizeCheckoutUrl(ShopifyIntegration.cart.checkoutUrl);
            } else {
                checkoutUrl = this.normalizeCheckoutUrl(checkoutUrl);
            }

            if (!checkoutUrl) {
                this.hideCheckoutLoader();
                if (isInAppBrowser) {
                    this.showNotification('Le paiement ne fonctionne pas dans le navigateur d\\'Instagram/Facebook/TikTok. Ouvrez le site dans Safari ou Chrome (menu \\u22EE puis "Ouvrir dans le navigateur").', 'error');
                } else {
                    this.showNotification('Erreur lors de la préparation du paiement. Veuillez réessayer.', 'error');
                }
                return;
            }

            // Show fallback button after 6 seconds in case redirect silently fails
            const fallbackTimer = setTimeout(() => {
                const loader = document.getElementById('checkout-loader-overlay');
                if (loader && !document.getElementById('checkout-fallback-btn')) {
                    const content = loader.querySelector('.checkout-loader-content');
                    if (content) {
                        const inAppMsg = isInAppBrowser
                            ? '<p style="color:#7A1821;font-size:0.9rem;margin:16px 0 8px 0;">Si rien ne se passe, ouvrez le site dans Safari ou Chrome.</p>'
                            : '';
                        const btn = document.createElement('div');
                        btn.id = 'checkout-fallback-btn';
                        btn.innerHTML = inAppMsg + '<a href="' + checkoutUrl + '" style="display:inline-block;margin-top:16px;padding:12px 24px;background:#7A1821;color:#fff;text-decoration:none;border-radius:8px;font-weight:600;">Cliquez ici pour payer</a>';
                        content.appendChild(btn);
                    }
                }
            }, 6000);

            // Short delay to let cookies/session settle, then redirect
            await new Promise(resolve => setTimeout(resolve, 600));
            try {
                window.location.href = checkoutUrl;
            } catch (e) {
                clearTimeout(fallbackTimer);
                this.hideCheckoutLoader();
                this.showNotification('Impossible d\\'ouvrir la page de paiement. Veuillez réessayer.', 'error');
            }
        } else {'''

if old_block not in content:
    print("ERREUR: bloc original introuvable. Le fichier a peut-être déjà été modifié.")
    exit(1)

content = content.replace(old_block, new_block)

with open('delivery.js', 'w', encoding='utf-8') as f:
    f.write(content)

print("✓ Bloc remplacé avec succès")
PYEOF

# Check syntax after
node -c "$FILE" && echo "✓ Syntaxe finale OK"

echo ""
echo "✅ Patch appliqué. Vérifications :"
grep -n "isInAppBrowser" "$FILE" | head -3
echo ""
echo "Pas besoin de redémarrer PM2 (fichier frontend)."
echo "Teste avec Ctrl+F5 sur le site."
