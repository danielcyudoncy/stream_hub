import * as crypto from "node:crypto";
import * as admin from "firebase-admin";
import {onRequest} from "firebase-functions/v2/https";
import {onConfigUpdated} from "firebase-functions/v2/remoteConfig";
import {defineSecret} from "firebase-functions/params";
import * as logger from "firebase-functions/logger";

admin.initializeApp();

const db = admin.firestore();
const paystackSecretKey = defineSecret("PAYSTACK_SECRET_KEY");

const DEFAULT_PLAN_CODE = "PLN_e4jdnvxfa9khg47";
const DEFAULT_PLAN_NAME = "Premium Account";
const DEFAULT_PLAN_AMOUNT = 100000;
const DEFAULT_PLAN_CURRENCY = "NGN";
const DEFAULT_PLAN_INTERVAL = "monthly";
const SUBSCRIPTION_DURATION_MS = 30 * 24 * 60 * 60 * 1000;

interface PlanDefinition {
  planCode: string;
  planName: string;
  amount: number;
  currency: string;
  interval: string;
  durationMs: number;
}

const PLAN_CATALOG: Record<string, PlanDefinition> = {
  [DEFAULT_PLAN_CODE]: {
    planCode: DEFAULT_PLAN_CODE,
    planName: DEFAULT_PLAN_NAME,
    amount: DEFAULT_PLAN_AMOUNT,
    currency: DEFAULT_PLAN_CURRENCY,
    interval: DEFAULT_PLAN_INTERVAL,
    durationMs: SUBSCRIPTION_DURATION_MS,
  },
};

function resolvePlan(rawPlanCode: unknown): PlanDefinition | null {
  const code =
    typeof rawPlanCode === "string" && rawPlanCode.trim()
      ? rawPlanCode.trim()
      : DEFAULT_PLAN_CODE;
  return PLAN_CATALOG[code] ?? null;
}

interface PaystackVerifyData {
  status?: string;
  reference?: string;
  amount?: number;
  currency?: string;
  paid_at?: string;
  next_payment_date?: string;
  email_token?: string;
  plan?: string | {plan_code?: string; amount?: number; currency?: string};
  subscription_code?: string;
  customer?: {
    email?: string;
    customer_code?: string;
  };
  metadata?: {
    user_id?: string;
  };
}

const DEFAULT_CALLBACK_URL = "https://standard.paystack.co/close";
const ALLOWED_CALLBACK_URLS = new Set<string>([
  DEFAULT_CALLBACK_URL,
  "https://streamhub-pro-website.web.app",
  "https://streamhub-pro-website.web.app/subscription/callback",
]);

interface SubscriptionDocument {
  userId: string;
  email: string;
  status: string;
  tier: string;
  planCode: string;
  planName: string;
  amount: number;
  currency: string;
  interval: string;
  subscriptionCode: string | null;
  customerCode: string | null;
  reference: string | null;
  startDate: string;
  expiryDate: string;
  createdAt: string;
  updatedAt: string;
  isAutoRenewing: boolean;
}

function subscriptionDocRef(userId: string) {
  return db
    .collection("users")
    .doc(userId)
    .collection("subscription")
    .doc("current");
}

function paystackSecretDocRef(userId: string) {
  // Top-level server-only collection (default-deny in firestore.rules)
  return db.collection("paystack_subscriptions").doc(userId);
}

function paystackReferenceDocRef(reference: string) {
  // Top-level server-only collection (default-deny in firestore.rules)
  return db.collection("paystack_references").doc(reference);
}

function paystackCustomerDocRef(customerCode: string) {
  // Top-level server-only collection mapping Paystack customer_code -> uid.
  return db.collection("paystack_customers").doc(customerCode);
}

function extractPlanCodeFromPaystack(data: PaystackVerifyData): string {
  const rawPlan = data.plan;
  if (typeof rawPlan === "string" && rawPlan.trim()) {
    return rawPlan.trim();
  }
  if (rawPlan && typeof rawPlan === "object" && rawPlan.plan_code?.trim()) {
    return rawPlan.plan_code.trim();
  }
  return DEFAULT_PLAN_CODE;
}

function validatePaystackPayment(data: PaystackVerifyData): {
  ok: true;
  plan: PlanDefinition;
} | {
  ok: false;
  reason: string;
} {
  const planCode = extractPlanCodeFromPaystack(data);
  const plan = PLAN_CATALOG[planCode];
  if (!plan) {
    return {ok: false, reason: `Unsupported plan code: ${planCode}`};
  }
  const planObj = typeof data.plan === "object" && data.plan ? data.plan : null;
  const rawCurrency = data.currency ?? planObj?.currency ?? "";
  const currency = rawCurrency.trim().toUpperCase();
  if (currency !== plan.currency) {
    return {
      ok: false,
      reason: `Unexpected currency: ${currency || "missing"}`,
    };
  }
  const rawAmount =
    typeof data.amount === "number" ? data.amount : planObj?.amount;
  if (typeof rawAmount !== "number" || rawAmount < plan.amount) {
    return {
      ok: false,
      reason: `Payment amount (${rawAmount ?? "missing"}) is below required amount (${plan.amount})`,
    };
  }
  return {ok: true, plan};
}

function extractBearerToken(authHeader: string | undefined): string | null {
  if (!authHeader || !authHeader.startsWith("Bearer ")) {
    return null;
  }
  const token = authHeader.slice("Bearer ".length).trim();
  return token.length > 0 ? token : null;
}

function isValidReferenceId(reference: string): boolean {
  return (
    /^[A-Za-z0-9._-]{4,128}$/.test(reference) &&
    reference !== "." &&
    reference !== ".."
  );
}

function buildActiveSubscriptionDoc(params: {
  userId: string;
  email: string;
  data: PaystackVerifyData;
  plan: PlanDefinition;
  existing?: Partial<SubscriptionDocument>;
}): SubscriptionDocument {
  const now = new Date();
  const paidAt = params.data.paid_at ? new Date(params.data.paid_at) : now;
  const validStart = Number.isNaN(paidAt.getTime()) ? now : paidAt;
  const nextPayment = params.data.next_payment_date
    ? new Date(params.data.next_payment_date)
    : null;
  const expiry =
    nextPayment && !Number.isNaN(nextPayment.getTime()) && nextPayment > validStart
      ? nextPayment
      : new Date(validStart.getTime() + params.plan.durationMs);

  return {
    userId: params.userId,
    email: params.data.customer?.email ?? params.email,
    status: "active",
    tier: "premium",
    planCode: params.plan.planCode,
    planName: params.plan.planName,
    amount: params.data.amount ?? params.plan.amount,
    currency: (params.data.currency ?? params.plan.currency).toUpperCase(),
    interval: params.plan.interval,
    subscriptionCode:
      params.data.subscription_code?.trim() ||
      params.existing?.subscriptionCode ||
      null,
    customerCode:
      params.data.customer?.customer_code?.trim() ||
      params.existing?.customerCode ||
      null,
    reference:
      params.data.reference?.trim() ||
      params.existing?.reference ||
      null,
    startDate: validStart.toISOString(),
    expiryDate: expiry.toISOString(),
    createdAt: params.existing?.createdAt ?? now.toISOString(),
    updatedAt: now.toISOString(),
    isAutoRenewing: true,
  };
}

function verifyPaystackSignature(
  rawBody: Buffer,
  signature: string | undefined,
  secret: string
): boolean {
  if (!signature || !secret) return false;
  const expected = crypto
    .createHmac("sha512", secret)
    .update(rawBody)
    .digest("hex");
  const expectedBuf = Buffer.from(expected, "utf8");
  const receivedBuf = Buffer.from(signature, "utf8");
  if (expectedBuf.length !== receivedBuf.length) {
    return false;
  }
  return crypto.timingSafeEqual(expectedBuf, receivedBuf);
}

/**
 * Paystack webhook receiver (`charge.success`, `subscription.create`,
 * `subscription.disable`, `subscription.not_renew`).
 *
 * Verifies the `x-paystack-signature` HMAC-SHA512 signature before writing
 * `/users/{userId}/subscription/current`.
 */
export const paystackWebhook = onRequest(
  {region: "us-central1", secrets: [paystackSecretKey]},
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const signature = req.get("x-paystack-signature");
    const rawBody = req.rawBody;
    if (!rawBody) {
      logger.warn("Rejected Paystack webhook missing rawBody");
      res.status(400).json({error: "Missing raw request body"});
      return;
    }
    if (
      !verifyPaystackSignature(rawBody, signature, paystackSecretKey.value())
    ) {
      logger.warn("Rejected Paystack webhook with invalid signature");
      res.status(401).json({error: "Invalid Paystack signature"});
      return;
    }

    const event = req.body?.event as string | undefined;
    const data = (req.body?.data ?? {}) as PaystackVerifyData;
    let userId = data.metadata?.user_id?.trim() ?? "";
    const customerCode = data.customer?.customer_code?.trim() ?? "";

    // Paystack often omits metadata.user_id on subscription.* events; resolve
    // the Firebase uid from the server-only customer mapping saved at checkout.
    if (!userId && customerCode) {
      const custSnap = await paystackCustomerDocRef(customerCode).get();
      userId = (custSnap.data()?.userId as string | undefined)?.trim() ?? "";
    }

    if (!userId) {
      logger.info(`Paystack webhook ${event ?? "unknown"} missing userId mapping`);
      res.status(200).json({received: true, skipped: "missing user_id"});
      return;
    }

    const docRef = subscriptionDocRef(userId);
    const existingSnap = await docRef.get();
    const existingData = existingSnap.data() as
      | Partial<SubscriptionDocument>
      | undefined;

    if (event === "charge.success" || event === "subscription.create") {
      const validation = validatePaystackPayment(data);
      if (!validation.ok) {
        logger.warn(
          `Rejected Paystack webhook (${event}) for user ${userId}: ${validation.reason}`
        );
        res.status(200).json({received: true, skipped: validation.reason});
        return;
      }

      const subscription = buildActiveSubscriptionDoc({
        userId,
        email: data.customer?.email ?? "",
        data,
        plan: validation.plan,
        existing: existingData,
      });
      await docRef.set(subscription, {merge: true});

      if (customerCode) {
        await paystackCustomerDocRef(customerCode).set(
          {userId, updatedAt: new Date().toISOString()},
          {merge: true}
        );
      }

      // Store Paystack email_token server-side so cancellation works securely.
      if (data.email_token?.trim() || data.subscription_code?.trim()) {
        await paystackSecretDocRef(userId).set(
          {
            ...(data.subscription_code?.trim()
              ? {subscriptionCode: data.subscription_code.trim()}
              : {}),
            ...(data.email_token?.trim()
              ? {emailToken: data.email_token.trim()}
              : {}),
            updatedAt: new Date().toISOString(),
          },
          {merge: true}
        );
      }

      if (data.reference?.trim()) {
        await paystackReferenceDocRef(data.reference.trim()).set(
          {
            userId,
            consumedAt: new Date().toISOString(),
            source: `webhook:${event}`,
          },
          {merge: true}
        );
      }

      logger.info(`Activated subscription via webhook for user ${userId}`);
    } else if (
      event === "subscription.disable" ||
      event === "subscription.not_renew"
    ) {
      await docRef.set(
        {
          status: event === "subscription.disable" ? "cancelled" : "active",
          isAutoRenewing: false,
          updatedAt: new Date().toISOString(),
        },
        {merge: true}
      );
      logger.info(`Updated auto-renew state (${event}) for user ${userId}`);
    }

    res.status(200).json({received: true});
  }
);

/**
 * Verifies a Paystack transaction reference on behalf of an authenticated
 * Firebase user and writes `/users/{uid}/subscription/current`.
 */
export const verifyPaystackTransaction = onRequest(
  {region: "us-central1", secrets: [paystackSecretKey], cors: true},
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const idToken = extractBearerToken(req.get("authorization"));
    if (!idToken) {
      res.status(401).json({error: "Missing Authorization Bearer token"});
      return;
    }

    let decoded: admin.auth.DecodedIdToken;
    try {
      decoded = await admin.auth().verifyIdToken(idToken);
    } catch (err) {
      logger.warn("Invalid Firebase ID token in verifyPaystackTransaction", err);
      res.status(401).json({error: "Invalid authentication token"});
      return;
    }

    const reference =
      typeof req.body?.reference === "string" ? req.body.reference.trim() : "";
    if (!reference || !isValidReferenceId(reference)) {
      res.status(400).json({error: "A valid transaction reference is required"});
      return;
    }

    const verifyResp = await fetch(
      `https://api.paystack.co/transaction/verify/${encodeURIComponent(reference)}`,
      {
        method: "GET",
        headers: {
          Authorization: `Bearer ${paystackSecretKey.value()}`,
          "Content-Type": "application/json",
        },
      }
    );

    const payload = (await verifyResp.json()) as {
      status?: boolean;
      message?: string;
      data?: PaystackVerifyData;
    };

    if (!verifyResp.ok || !payload.status || payload.data?.status !== "success") {
      res.status(400).json({
        error: payload.message ?? "Transaction verification failed",
        transactionStatus: payload.data?.status ?? null,
      });
      return;
    }

    const metaUid = payload.data.metadata?.user_id?.trim();
    if (!metaUid || metaUid !== decoded.uid) {
      res.status(403).json({
        error: "Transaction does not belong to the authenticated user",
      });
      return;
    }

    const validation = validatePaystackPayment(payload.data);
    if (!validation.ok) {
      logger.warn(
        `Rejected verifyPaystackTransaction for ${decoded.uid}: ${validation.reason}`
      );
      res.status(400).json({error: validation.reason});
      return;
    }

    const refDoc = paystackReferenceDocRef(reference);
    const docRef = subscriptionDocRef(decoded.uid);

    const txResult = await db.runTransaction(async (tx) => {
      const [refSnap, existingSnap] = await Promise.all([
        tx.get(refDoc),
        tx.get(docRef),
      ]);

      if (refSnap.exists) {
        const ownerUid = refSnap.data()?.userId as string | undefined;
        if (ownerUid && ownerUid !== decoded.uid) {
          return {conflict: true as const};
        }
        // Idempotent replay by the same owner: return current state without
        // overwriting cancelled/expired status back to active.
        if (existingSnap.exists && existingSnap.data()) {
          return {
            conflict: false as const,
            subscription: existingSnap.data() as SubscriptionDocument,
          };
        }
      }

      const existingData = existingSnap.data() as
        | Partial<SubscriptionDocument>
        | undefined;
      const subscription = buildActiveSubscriptionDoc({
        userId: decoded.uid,
        email: decoded.email ?? "",
        data: payload.data!,
        plan: validation.plan,
        existing: existingData,
      });

      tx.set(refDoc, {
        userId: decoded.uid,
        consumedAt: new Date().toISOString(),
        amount: subscription.amount,
        currency: subscription.currency,
        planCode: subscription.planCode,
        source: "verify",
      });
      tx.set(docRef, subscription, {merge: true});
      const verifiedCustomerCode =
        payload.data?.customer?.customer_code?.trim() ?? "";
      if (verifiedCustomerCode) {
        tx.set(
          paystackCustomerDocRef(verifiedCustomerCode),
          {userId: decoded.uid, updatedAt: new Date().toISOString()},
          {merge: true}
        );
      }
      if (payload.data?.email_token?.trim() || payload.data?.subscription_code?.trim()) {
        tx.set(
          paystackSecretDocRef(decoded.uid),
          {
            ...(payload.data?.subscription_code?.trim()
              ? {subscriptionCode: payload.data.subscription_code.trim()}
              : {}),
            ...(payload.data?.email_token?.trim()
              ? {emailToken: payload.data.email_token.trim()}
              : {}),
            updatedAt: new Date().toISOString(),
          },
          {merge: true}
        );
      }

      return {conflict: false as const, subscription};
    });

    if (txResult.conflict) {
      res.status(403).json({
        error: "Transaction reference has already been redeemed",
      });
      return;
    }

    res.status(200).json({subscription: txResult.subscription});
  }
);

/**
 * Grants a one-time 30-day free trial for an authenticated user if no remote
 * subscription document exists yet.
 */
export const grantTrialSubscription = onRequest(
  {region: "us-central1", cors: true},
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const idToken = extractBearerToken(req.get("authorization"));
    if (!idToken) {
      res.status(401).json({error: "Missing Authorization Bearer token"});
      return;
    }

    let decoded: admin.auth.DecodedIdToken;
    try {
      decoded = await admin.auth().verifyIdToken(idToken);
    } catch {
      res.status(401).json({error: "Invalid authentication token"});
      return;
    }

    const docRef = subscriptionDocRef(decoded.uid);
    const result = await db.runTransaction(async (tx) => {
      const snap = await tx.get(docRef);
      if (snap.exists && snap.data()) {
        return snap.data() as SubscriptionDocument;
      }
      const now = new Date();
      const expiry = new Date(now.getTime() + SUBSCRIPTION_DURATION_MS);
      const trialDoc: SubscriptionDocument = {
        userId: decoded.uid,
        email: decoded.email ?? "",
        status: "trial",
        tier: "premium",
        planCode: "FREE_TRIAL_30D",
        planName: "30-Day Free Trial",
        amount: 0,
        currency: DEFAULT_PLAN_CURRENCY,
        interval: "trial",
        subscriptionCode: null,
        customerCode: null,
        reference: null,
        startDate: now.toISOString(),
        expiryDate: expiry.toISOString(),
        createdAt: now.toISOString(),
        updatedAt: now.toISOString(),
        isAutoRenewing: false,
      };
      tx.set(docRef, trialDoc);
      return trialDoc;
    });

    res.status(200).json({subscription: result});
  }
);

/**
 * Initializes a Paystack checkout transaction for an authenticated Firebase
 * user without shipping `PAYSTACK_SECRET_KEY` inside client binaries.
 */
export const initializePaystackTransaction = onRequest(
  {region: "us-central1", secrets: [paystackSecretKey], cors: true},
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const idToken = extractBearerToken(req.get("authorization"));
    if (!idToken) {
      res.status(401).json({error: "Missing Authorization Bearer token"});
      return;
    }

    let decoded: admin.auth.DecodedIdToken;
    try {
      decoded = await admin.auth().verifyIdToken(idToken);
    } catch {
      res.status(401).json({error: "Invalid authentication token"});
      return;
    }

    const emailRaw =
      typeof req.body?.email === "string"
        ? req.body.email.trim().toLowerCase()
        : decoded.email?.toLowerCase() ?? "";
    const plan = resolvePlan(req.body?.planCode);
    if (!plan) {
      res.status(400).json({error: "Unsupported subscription plan"});
      return;
    }
    // Always generate the checkout reference server-side to avoid collisions
    // or invalid Firestore document IDs.
    const reference = `SH_${Date.now()}_${crypto.randomBytes(6).toString("hex")}`;
    const rawCallbackUrl =
      typeof req.body?.callbackUrl === "string"
        ? req.body.callbackUrl.trim()
        : "";
    const callbackUrl = ALLOWED_CALLBACK_URLS.has(rawCallbackUrl)
      ? rawCallbackUrl
      : DEFAULT_CALLBACK_URL;

    if (!emailRaw) {
      res.status(400).json({error: "Email is required"});
      return;
    }

    const paystackResp = await fetch(
      "https://api.paystack.co/transaction/initialize",
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${paystackSecretKey.value()}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          email: emailRaw,
          amount: plan.amount,
          currency: plan.currency,
          plan: plan.planCode,
          reference,
          callback_url: callbackUrl,
          metadata: {
            user_id: decoded.uid,
            app: "StreamHub Pro",
          },
        }),
      }
    );

    const payload = (await paystackResp.json()) as Record<string, unknown>;
    res.status(paystackResp.status).json(payload);
  }
);

/**
 * Disables auto-renewing Paystack subscription for the authenticated user and
 * updates Firestore state.
 */
export const disablePaystackSubscription = onRequest(
  {region: "us-central1", secrets: [paystackSecretKey], cors: true},
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const idToken = extractBearerToken(req.get("authorization"));
    if (!idToken) {
      res.status(401).json({error: "Missing Authorization Bearer token"});
      return;
    }

    let decoded: admin.auth.DecodedIdToken;
    try {
      decoded = await admin.auth().verifyIdToken(idToken);
    } catch {
      res.status(401).json({error: "Invalid authentication token"});
      return;
    }

    const docRef = subscriptionDocRef(decoded.uid);
    const [snap, secretSnap] = await Promise.all([
      docRef.get(),
      paystackSecretDocRef(decoded.uid).get(),
    ]);
    // Strictly bind cancellation to the authenticated user's stored code.
    const code = (
      (snap.data()?.subscriptionCode as string | undefined) ??
      (secretSnap.data()?.subscriptionCode as string | undefined) ??
      ""
    ).trim();
    const storedEmailToken = (
      (secretSnap.data()?.emailToken as string | undefined) ?? ""
    ).trim();
    const clientToken =
      typeof req.body?.token === "string" ? req.body.token.trim() : "";
    const token = storedEmailToken || clientToken;

    if (!code) {
      res.status(404).json({error: "No active subscription code found"});
      return;
    }
    if (!token) {
      res.status(400).json({
        error: "Paystack email token is unavailable for this subscription. Please use the manage link in your Paystack receipt email.",
      });
      return;
    }

    const body: Record<string, string> = {code, token};

    const paystackResp = await fetch(
      "https://api.paystack.co/subscription/disable",
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${paystackSecretKey.value()}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(body),
      }
    );

    if (!paystackResp.ok) {
      const errJson = (await paystackResp.json()) as {message?: string};
      res.status(paystackResp.status).json({
        success: false,
        error: errJson.message ?? "Failed to disable subscription",
      });
      return;
    }

    await docRef.set(
      {
        status: "cancelled",
        isAutoRenewing: false,
        updatedAt: new Date().toISOString(),
      },
      {merge: true}
    );
    res.status(200).json({success: true});
  }
);

/**
 * Generates a self-service Paystack subscription manage link for the
 * authenticated user's own subscription.
 */
export const getPaystackManageLink = onRequest(
  {region: "us-central1", secrets: [paystackSecretKey], cors: true},
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const idToken = extractBearerToken(req.get("authorization"));
    if (!idToken) {
      res.status(401).json({error: "Missing Authorization Bearer token"});
      return;
    }

    let decoded: admin.auth.DecodedIdToken;
    try {
      decoded = await admin.auth().verifyIdToken(idToken);
    } catch {
      res.status(401).json({error: "Invalid authentication token"});
      return;
    }

    const snap = await subscriptionDocRef(decoded.uid).get();
    // Strictly bind manage link lookup to the authenticated user's stored code.
    const code = (
      (snap.data()?.subscriptionCode as string | undefined) ?? ""
    ).trim();
    if (!code) {
      res.status(404).json({error: "No subscription code found"});
      return;
    }

    const paystackResp = await fetch(
      `https://api.paystack.co/subscription/${encodeURIComponent(code)}/manage/link`,
      {
        method: "GET",
        headers: {
          Authorization: `Bearer ${paystackSecretKey.value()}`,
          "Content-Type": "application/json",
        },
      }
    );
    const payload = (await paystackResp.json()) as {data?: {link?: string}};
    if (!paystackResp.ok) {
      res.status(paystackResp.status).json({link: null});
      return;
    }
    res.status(200).json({link: payload.data?.link ?? null});
  }
);

const APP_UPDATES_TOPIC = "app_updates";
const APP_UPDATE_BROADCAST_DOC = "system_state/app_update_broadcast";

function readTemplateString(
  parameters: Record<string, {defaultValue?: {value?: string}}>,
  key: string
): string {
  const val = parameters[key]?.defaultValue?.value;
  return typeof val === "string" ? val.trim() : "";
}

function readTemplateInt(
  parameters: Record<string, {defaultValue?: {value?: string}}>,
  key: string
): number {
  const parsed = Number.parseInt(readTemplateString(parameters, key), 10);
  return Number.isFinite(parsed) ? parsed : 0;
}

function readTemplateBool(
  parameters: Record<string, {defaultValue?: {value?: string}}>,
  key: string
): boolean {
  const val = readTemplateString(parameters, key).toLowerCase();
  return val === "true" || val === "1";
}

/**
 * Broadcasts an instant FCM push notification to the `app_updates` topic
 * whenever a newer `latest_version_code` is published in Firebase Remote Config.
 *
 * Uses `system_state/app_update_broadcast` to deduplicate so editing unrelated
 * Remote Config parameters or release-note wording never spams users.
 */
export const onAppUpdateConfigPublished = onConfigUpdated(
  {region: "us-central1"},
  async (event) => {
    const versionNumber = event.data?.versionNumber;
    const template = await admin.remoteConfig().getTemplate();
    const params = template.parameters as Record<
      string,
      {defaultValue?: {value?: string}}
    >;

    const latestBuild = readTemplateInt(params, "latest_version_code");
    const latestVersion = readTemplateString(params, "latest_version_name");
    const forceUpdate = readTemplateBool(params, "force_update");
    const apkUrl = readTemplateString(params, "apk_download_url");
    const releaseNotes = readTemplateString(params, "release_notes");

    if (latestBuild <= 0 || !apkUrl) {
      logger.info(
        `Skipping app_updates broadcast (rcVersion=${versionNumber}): missing latest_version_code or apk_download_url`
      );
      return;
    }

    const stateRef = db.doc(APP_UPDATE_BROADCAST_DOC);
    const claim = await db.runTransaction(async (tx) => {
      const snap = await tx.get(stateRef);
      const lastNotifiedBuild = Number(snap.data()?.lastNotifiedBuild ?? 0);
      if (latestBuild <= lastNotifiedBuild) {
        return {shouldBroadcast: false, previousBuild: lastNotifiedBuild};
      }
      tx.set(
        stateRef,
        {
          lastNotifiedBuild: latestBuild,
          lastNotifiedVersion: latestVersion || String(latestBuild),
          forceUpdate,
          remoteConfigVersion: versionNumber ?? null,
          notifiedAt: new Date().toISOString(),
        },
        {merge: true}
      );
      return {shouldBroadcast: true, previousBuild: lastNotifiedBuild};
    });

    if (!claim.shouldBroadcast) {
      logger.info(
        `Skipping duplicate app_updates broadcast for build ${latestBuild} (rcVersion=${versionNumber})`
      );
      return;
    }

    const versionLabel = latestVersion
      ? `v${latestVersion} (Build ${latestBuild})`
      : `Build ${latestBuild}`;
    const firstNote = releaseNotes
      .split("\n")
      .map((line) => line.replace(/^[\s*\-•]+/, "").trim())
      .find((line) => line.length > 0);
    const body = firstNote
      ? `${versionLabel} is ready — ${firstNote}`
      : `${versionLabel} is ready to install. Tap to update now.`;

    try {
      const messageId = await admin.messaging().send({
        topic: APP_UPDATES_TOPIC,
        notification: {
          title: forceUpdate
            ? `Required Update Available (${versionLabel})`
            : `StreamHub Pro Update Available`,
          body,
        },
        data: {
          type: "app_update",
          latest_version_code: String(latestBuild),
          latest_version_name: latestVersion,
          force_update: String(forceUpdate),
          apk_download_url: apkUrl,
        },
        android: {
          priority: "high",
          notification: {
            channelId: APP_UPDATES_TOPIC,
            priority: "high",
            defaultSound: true,
          },
        },
        apns: {
          payload: {
            aps: {
              sound: "default",
            },
          },
        },
      });

      logger.info(
        `Broadcasted app_updates FCM notification for ${versionLabel} (messageId=${messageId})`
      );
    } catch (err) {
      // Roll back the claimed build so the next trigger/retry can still send.
      await stateRef.set(
        {
          lastNotifiedBuild: claim.previousBuild,
          lastError: err instanceof Error ? err.message : String(err),
          lastErrorAt: new Date().toISOString(),
        },
        {merge: true}
      );
      throw err;
    }
  }
);

// ============================================================================
// Super-Admin Management Endpoints
// ============================================================================

const ADMIN_OWNER_PLAN_CODE = "OWNER_LIFETIME_VIP";
const ADMIN_OWNER_PLAN_NAME = "👑 Owner Lifetime VIP";
const ADMIN_COMP_LIFETIME_PLAN_CODE = "COMP_LIFETIME_VIP";
const ADMIN_COMP_LIFETIME_PLAN_NAME = "Comped Lifetime Premium";
const ADMIN_COMP_TRIAL_PLAN_CODE = "FREE_TRIAL_30D";
const ADMIN_COMP_TRIAL_PLAN_NAME = "30-Day Free Trial";
const ADMIN_LIFETIME_EXPIRY_ISO = "2099-12-31T23:59:59.000Z";
const ADMIN_MAX_PAGE_SIZE = 100;
const ADMIN_DEFAULT_PAGE_SIZE = 50;

interface AdminCaller {
  uid: string;
  email: string | null;
}

/**
 * Verifies that the HTTP request carries a valid Firebase ID token belonging
 * to a user with the `superAdmin: true` custom claim.
 */
async function requireSuperAdmin(
  req: {headers: {authorization?: string}},
  res: {status: (code: number) => {json: (body: unknown) => void}}
): Promise<AdminCaller | null> {
  const token = extractBearerToken(req.headers.authorization);
  if (!token) {
    res.status(401).json({error: "Missing Authorization Bearer token."});
    return null;
  }

  let decoded: admin.auth.DecodedIdToken;
  try {
    decoded = await admin.auth().verifyIdToken(token);
  } catch (err) {
    logger.warn("Super-admin token verification failed", {
      error: err instanceof Error ? err.message : String(err),
    });
    res.status(401).json({error: "Invalid or expired Firebase ID token."});
    return null;
  }

  if (decoded.superAdmin !== true) {
    logger.warn("Unauthorized super-admin access attempt", {
      uid: decoded.uid,
    });
    res.status(403).json({error: "Forbidden: super admin privileges required."});
    return null;
  }

  return {
    uid: decoded.uid,
    email: decoded.email ?? null,
  };
}

function isValidUid(uid: string): boolean {
  return uid.length >= 1 && uid.length <= 128 && !uid.includes("/");
}

async function recordAdminAuditLog(params: {
  actor: AdminCaller;
  targetUid: string;
  targetEmail: string | null;
  action: string;
  reason?: string | null;
  metadata?: Record<string, unknown>;
}): Promise<void> {
  await db.collection("admin_audit_logs").add({
    actorUid: params.actor.uid,
    actorEmail: params.actor.email,
    targetUid: params.targetUid,
    targetEmail: params.targetEmail,
    action: params.action,
    reason: params.reason?.trim() || null,
    metadata: params.metadata ?? {},
    source: "cloud_function",
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
}

/**
 * Lists Firebase Auth users joined with their Firestore subscription status.
 *
 * GET /adminListUsers?limit=50&pageToken=<token>
 * Requires `Authorization: Bearer <idToken>` with `superAdmin: true`.
 */
export const adminListUsers = onRequest(
  {region: "us-central1", cors: true},
  async (req, res) => {
    if (req.method !== "GET") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const caller = await requireSuperAdmin(req, res);
    if (!caller) return;

    const rawLimit = Number(req.query.limit ?? ADMIN_DEFAULT_PAGE_SIZE);
    const limit = Number.isFinite(rawLimit)
      ? Math.min(Math.max(Math.trunc(rawLimit), 1), ADMIN_MAX_PAGE_SIZE)
      : ADMIN_DEFAULT_PAGE_SIZE;
    const pageToken =
      typeof req.query.pageToken === "string" && req.query.pageToken.trim()
        ? req.query.pageToken.trim()
        : undefined;

    try {
      const listResult = await admin.auth().listUsers(limit, pageToken);
      const users = listResult.users;

      const subRefs = users.map((u) => subscriptionDocRef(u.uid));
      const subSnaps =
        subRefs.length > 0 ? await db.getAll(...subRefs) : [];

      const items = users.map((u, idx) => {
        const subData = subSnaps[idx]?.data() ?? null;
        return {
          uid: u.uid,
          email: u.email ?? null,
          displayName: u.displayName ?? null,
          disabled: u.disabled,
          isSuperAdmin: u.customClaims?.superAdmin === true,
          providers: u.providerData.map((p) => p.providerId),
          createdAt: u.metadata.creationTime ?? null,
          lastSignInAt: u.metadata.lastSignInTime ?? null,
          subscription: subData
            ? {
                status: subData.status ?? "none",
                tier: subData.tier ?? "free",
                planCode: subData.planCode ?? "",
                planName: subData.planName ?? "Free Tier",
                interval: subData.interval ?? "none",
                expiryDate: subData.expiryDate ?? null,
                isAutoRenewing: Boolean(subData.isAutoRenewing),
                reference: subData.reference ?? null,
              }
            : null,
        };
      });

      res.status(200).json({
        users: items,
        nextPageToken: listResult.pageToken ?? null,
      });
    } catch (err) {
      logger.error("adminListUsers failed", {
        actorUid: caller.uid,
        error: err instanceof Error ? err.message : String(err),
      });
      res.status(500).json({error: "Failed to list users."});
    }
  }
);

/**
 * Grants a comped/lifetime/custom-duration premium subscription (or owner VIP)
 * to a target user and records an entry in `admin_audit_logs`.
 *
 * POST /adminGrantSubscription
 * Body: { uid?: string, email?: string, grantType?: "lifetime" | "owner_vip" | "trial" | "days", days?: number, reason?: string }
 */
export const adminGrantSubscription = onRequest(
  {region: "us-central1", cors: true},
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const caller = await requireSuperAdmin(req, res);
    if (!caller) return;

    const body = (req.body ?? {}) as {
      uid?: unknown;
      email?: unknown;
      grantType?: unknown;
      days?: unknown;
      reason?: unknown;
    };

    const rawUid = typeof body.uid === "string" ? body.uid.trim() : "";
    const rawEmail = typeof body.email === "string" ? body.email.trim() : "";
    const grantType =
      typeof body.grantType === "string" && body.grantType.trim()
        ? body.grantType.trim().toLowerCase()
        : "lifetime";
    const reason =
      typeof body.reason === "string" ? body.reason.trim().slice(0, 500) : null;

    if ((!rawUid && !rawEmail) || (rawUid && rawEmail)) {
      res.status(400).json({error: "Provide exactly one of uid or email."});
      return;
    }
    if (rawUid && !isValidUid(rawUid)) {
      res.status(400).json({error: "Invalid uid."});
      return;
    }

    try {
      const targetUser = rawUid
        ? await admin.auth().getUser(rawUid)
        : await admin.auth().getUserByEmail(rawEmail);

      const now = new Date();
      const nowIso = now.toISOString();
      const subRef = subscriptionDocRef(targetUser.uid);
      const existingSnap = await subRef.get();
      const existingData = existingSnap.data();
      const existingCreatedAt =
        typeof existingData?.createdAt === "string"
          ? existingData.createdAt
          : nowIso;

      let status = "active";
      let planCode = ADMIN_COMP_LIFETIME_PLAN_CODE;
      let planName = ADMIN_COMP_LIFETIME_PLAN_NAME;
      let interval = "lifetime";
      let expiryDate = ADMIN_LIFETIME_EXPIRY_ISO;
      let extendedFrom: string | null = null;

      if (grantType === "owner_vip") {
        planCode = ADMIN_OWNER_PLAN_CODE;
        planName = ADMIN_OWNER_PLAN_NAME;
        interval = "lifetime";
        expiryDate = ADMIN_LIFETIME_EXPIRY_ISO;
      } else if (grantType === "trial") {
        status = "trial";
        planCode = ADMIN_COMP_TRIAL_PLAN_CODE;
        planName = ADMIN_COMP_TRIAL_PLAN_NAME;
        interval = "trial";
        expiryDate = new Date(
          now.getTime() + SUBSCRIPTION_DURATION_MS
        ).toISOString();
      } else if (grantType === "days") {
        const days = Number(body.days);
        if (!Number.isFinite(days) || days < 1 || days > 3650) {
          res.status(400).json({
            error: "When grantType is 'days', days must be between 1 and 3650.",
          });
          return;
        }
        const wholeDays = Math.trunc(days);
        const existingStatus =
          typeof existingData?.status === "string" ? existingData.status : "";
        const existingTier =
          typeof existingData?.tier === "string" ? existingData.tier : "";
        const existingExpiryMs =
          typeof existingData?.expiryDate === "string"
            ? Date.parse(existingData.expiryDate)
            : NaN;
        const isActiveUnexpired =
          (existingStatus === "active" || existingStatus === "trial") &&
          existingTier === "premium" &&
          Number.isFinite(existingExpiryMs) &&
          existingExpiryMs > now.getTime();
        const isLifetimePass =
          existingData?.interval === "lifetime" ||
          existingData?.planCode === ADMIN_OWNER_PLAN_CODE ||
          existingData?.planCode === ADMIN_COMP_LIFETIME_PLAN_CODE;

        const baseTimeMs =
          isActiveUnexpired && !isLifetimePass
            ? existingExpiryMs
            : now.getTime();
        if (isActiveUnexpired && !isLifetimePass) {
          extendedFrom = new Date(existingExpiryMs).toISOString();
        }

        planCode = `COMP_${wholeDays}D`;
        planName = extendedFrom
          ? `Comped Premium (+${wholeDays} days)`
          : `Comped Premium (${wholeDays} days)`;
        interval = "custom";
        expiryDate = new Date(
          baseTimeMs + wholeDays * 24 * 60 * 60 * 1000
        ).toISOString();
      } else if (grantType !== "lifetime") {
        res.status(400).json({
          error: "Invalid grantType. Use 'lifetime', 'owner_vip', 'trial', or 'days'.",
        });
        return;
      }

      const subscriptionDoc: SubscriptionDocument = {
        userId: targetUser.uid,
        email: targetUser.email ?? "",
        status,
        tier: "premium",
        planCode,
        planName,
        amount: 0,
        currency: DEFAULT_PLAN_CURRENCY,
        interval,
        subscriptionCode: null,
        customerCode: null,
        reference: `admin_grant_${grantType}_${now.getTime()}`,
        startDate: nowIso,
        expiryDate,
        createdAt: existingCreatedAt,
        updatedAt: nowIso,
        isAutoRenewing: false,
      };

      await subRef.set(subscriptionDoc);
      await recordAdminAuditLog({
        actor: caller,
        targetUid: targetUser.uid,
        targetEmail: targetUser.email ?? null,
        action: "grant_subscription",
        reason,
        metadata: {
          grantType,
          planCode,
          expiryDate,
          ...(extendedFrom ? {extendedFrom} : {}),
        },
      });

      res.status(200).json({
        success: true,
        subscription: subscriptionDoc,
      });
    } catch (err) {
      const code = (err as {code?: string})?.code;
      if (code === "auth/user-not-found") {
        res.status(404).json({error: "User not found."});
        return;
      }
      logger.error("adminGrantSubscription failed", {
        actorUid: caller.uid,
        error: err instanceof Error ? err.message : String(err),
      });
      res.status(500).json({error: "Failed to grant subscription."});
    }
  }
);

/**
 * Revokes a user's active subscription access immediately and records an audit log.
 *
 * POST /adminRevokeSubscription
 * Body: { uid?: string, email?: string, reason?: string }
 */
export const adminRevokeSubscription = onRequest(
  {region: "us-central1", cors: true},
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const caller = await requireSuperAdmin(req, res);
    if (!caller) return;

    const body = (req.body ?? {}) as {
      uid?: unknown;
      email?: unknown;
      reason?: unknown;
    };

    const rawUid = typeof body.uid === "string" ? body.uid.trim() : "";
    const rawEmail = typeof body.email === "string" ? body.email.trim() : "";
    const reason =
      typeof body.reason === "string" ? body.reason.trim().slice(0, 500) : null;

    if ((!rawUid && !rawEmail) || (rawUid && rawEmail)) {
      res.status(400).json({error: "Provide exactly one of uid or email."});
      return;
    }
    if (rawUid && !isValidUid(rawUid)) {
      res.status(400).json({error: "Invalid uid."});
      return;
    }

    try {
      const targetUser = rawUid
        ? await admin.auth().getUser(rawUid)
        : await admin.auth().getUserByEmail(rawEmail);

      const nowIso = new Date().toISOString();
      const subRef = subscriptionDocRef(targetUser.uid);
      const existingSnap = await subRef.get();
      const existing = existingSnap.data();

      const updatedDoc: SubscriptionDocument = {
        userId: targetUser.uid,
        email: targetUser.email ?? "",
        status: "cancelled",
        tier: "free",
        planCode:
          typeof existing?.planCode === "string" ? existing.planCode : "",
        planName: "Free Tier",
        amount: 0,
        currency: DEFAULT_PLAN_CURRENCY,
        interval: "none",
        subscriptionCode: null,
        customerCode:
          typeof existing?.customerCode === "string"
            ? existing.customerCode
            : null,
        reference:
          typeof existing?.reference === "string" ? existing.reference : null,
        startDate:
          typeof existing?.startDate === "string" ? existing.startDate : nowIso,
        expiryDate: nowIso,
        createdAt:
          typeof existing?.createdAt === "string" ? existing.createdAt : nowIso,
        updatedAt: nowIso,
        isAutoRenewing: false,
      };

      await subRef.set(updatedDoc);
      await recordAdminAuditLog({
        actor: caller,
        targetUid: targetUser.uid,
        targetEmail: targetUser.email ?? null,
        action: "revoke_subscription",
        reason,
        metadata: {
          previousStatus: existing?.status ?? "none",
          previousPlanCode: existing?.planCode ?? null,
        },
      });

      res.status(200).json({
        success: true,
        subscription: updatedDoc,
      });
    } catch (err) {
      const code = (err as {code?: string})?.code;
      if (code === "auth/user-not-found") {
        res.status(404).json({error: "User not found."});
        return;
      }
      logger.error("adminRevokeSubscription failed", {
        actorUid: caller.uid,
        error: err instanceof Error ? err.message : String(err),
      });
      res.status(500).json({error: "Failed to revoke subscription."});
    }
  }
);

/**
 * Returns aggregate user & subscription counts for the super-admin overview.
 *
 * GET /adminGetStats
 * Requires `Authorization: Bearer <idToken>` with `superAdmin: true`.
 */
export const adminGetStats = onRequest(
  {region: "us-central1", cors: true},
  async (req, res) => {
    if (req.method !== "GET") {
      res.status(405).json({error: "Method not allowed"});
      return;
    }

    const caller = await requireSuperAdmin(req, res);
    if (!caller) return;

    try {
      let totalUsers = 0;
      let superAdmins = 0;
      let disabledUsers = 0;
      let nextPageToken: string | undefined;

      let activePaid = 0;
      let activeTrial = 0;
      let activeComped = 0;
      let activeOwnerVip = 0;
      let cancelledOrExpired = 0;
      const nowMs = Date.now();

      do {
        const page = await admin.auth().listUsers(1000, nextPageToken);
        totalUsers += page.users.length;
        for (const u of page.users) {
          if (u.customClaims?.superAdmin === true) superAdmins += 1;
          if (u.disabled) disabledUsers += 1;
        }

        const subRefs = page.users.map((u) => subscriptionDocRef(u.uid));
        const subSnaps: admin.firestore.DocumentSnapshot[] = [];
        const batchSize = 500;
        for (let i = 0; i < subRefs.length; i += batchSize) {
          const chunk = subRefs.slice(i, i + batchSize);
          if (chunk.length > 0) {
            const snaps = await db.getAll(...chunk);
            subSnaps.push(...snaps);
          }
        }

        for (const snap of subSnaps) {
          if (!snap.exists) continue;
          const data = snap.data() ?? {};
          const status = typeof data.status === "string" ? data.status : "none";
          const tier = typeof data.tier === "string" ? data.tier : "free";
          const planCode =
            typeof data.planCode === "string" ? data.planCode : "";
          const amount = typeof data.amount === "number" ? data.amount : 0;
          const expiryMs =
            typeof data.expiryDate === "string"
              ? Date.parse(data.expiryDate)
              : NaN;
          const isUnexpired = Number.isNaN(expiryMs) || expiryMs > nowMs;

          if (status === "trial" && isUnexpired && tier === "premium") {
            activeTrial += 1;
          } else if (status === "active" && isUnexpired && tier === "premium") {
            if (planCode === ADMIN_OWNER_PLAN_CODE) {
              activeOwnerVip += 1;
            } else if (amount <= 0 || planCode.startsWith("COMP_")) {
              activeComped += 1;
            } else {
              activePaid += 1;
            }
          } else if (status === "cancelled" || status === "expired" || !isUnexpired) {
            cancelledOrExpired += 1;
          }
        }

        nextPageToken = page.pageToken;
      } while (nextPageToken);

      res.status(200).json({
        totalUsers,
        superAdmins,
        disabledUsers,
        activePaid,
        activeTrial,
        activeComped,
        activeOwnerVip,
        cancelledOrExpired,
        generatedAt: new Date().toISOString(),
      });
    } catch (err) {
      logger.error("adminGetStats failed", {
        actorUid: caller.uid,
        error: err instanceof Error ? err.message : String(err),
      });
      res.status(500).json({error: "Failed to compute admin stats."});
    }
  }
);
