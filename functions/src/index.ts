import * as crypto from "node:crypto";
import * as admin from "firebase-admin";
import {onRequest} from "firebase-functions/v2/https";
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

interface PaystackVerifyData {
  status?: string;
  reference?: string;
  amount?: number;
  currency?: string;
  paid_at?: string;
  plan?: string | {plan_code?: string};
  subscription_code?: string;
  customer?: {
    email?: string;
    customer_code?: string;
  };
  metadata?: {
    user_id?: string;
  };
}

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

function extractBearerToken(authHeader: string | undefined): string | null {
  if (!authHeader || !authHeader.startsWith("Bearer ")) {
    return null;
  }
  const token = authHeader.slice("Bearer ".length).trim();
  return token.length > 0 ? token : null;
}

function buildActiveSubscriptionDoc(params: {
  userId: string;
  email: string;
  data: PaystackVerifyData;
  existingCreatedAt?: string;
}): SubscriptionDocument {
  const now = new Date();
  const paidAt = params.data.paid_at ? new Date(params.data.paid_at) : now;
  const validStart = Number.isNaN(paidAt.getTime()) ? now : paidAt;
  const expiry = new Date(validStart.getTime() + SUBSCRIPTION_DURATION_MS);

  const rawPlan = params.data.plan;
  const planCode =
    typeof rawPlan === "string"
      ? rawPlan
      : rawPlan?.plan_code ?? DEFAULT_PLAN_CODE;

  return {
    userId: params.userId,
    email: params.data.customer?.email ?? params.email,
    status: "active",
    tier: "premium",
    planCode,
    planName: DEFAULT_PLAN_NAME,
    amount:
      typeof params.data.amount === "number"
        ? params.data.amount
        : DEFAULT_PLAN_AMOUNT,
    currency: params.data.currency ?? DEFAULT_PLAN_CURRENCY,
    interval: DEFAULT_PLAN_INTERVAL,
    subscriptionCode: params.data.subscription_code ?? null,
    customerCode: params.data.customer?.customer_code ?? null,
    reference: params.data.reference ?? null,
    startDate: validStart.toISOString(),
    expiryDate: expiry.toISOString(),
    createdAt: params.existingCreatedAt ?? now.toISOString(),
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
    const rawBody = req.rawBody ?? Buffer.from(JSON.stringify(req.body ?? {}));
    if (
      !verifyPaystackSignature(rawBody, signature, paystackSecretKey.value())
    ) {
      logger.warn("Rejected Paystack webhook with invalid signature");
      res.status(401).json({error: "Invalid Paystack signature"});
      return;
    }

    const event = req.body?.event as string | undefined;
    const data = (req.body?.data ?? {}) as PaystackVerifyData & {
      email_token?: string;
    };
    const userId = data.metadata?.user_id?.trim();

    if (!userId) {
      logger.info(`Paystack webhook ${event ?? "unknown"} missing metadata.user_id`);
      res.status(200).json({received: true, skipped: "missing user_id"});
      return;
    }

    const docRef = subscriptionDocRef(userId);
    const existingSnap = await docRef.get();
    const existingCreatedAt = existingSnap.data()?.createdAt as
      | string
      | undefined;

    if (event === "charge.success" || event === "subscription.create") {
      const subscription = buildActiveSubscriptionDoc({
        userId,
        email: data.customer?.email ?? "",
        data,
        existingCreatedAt,
      });
      await docRef.set(subscription, {merge: true});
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
    if (!reference) {
      res.status(400).json({error: "Transaction reference is required"});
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
    if (metaUid && metaUid !== decoded.uid) {
      res.status(403).json({
        error: "Transaction does not belong to the authenticated user",
      });
      return;
    }

    const docRef = subscriptionDocRef(decoded.uid);
    const existingSnap = await docRef.get();
    const existingCreatedAt = existingSnap.data()?.createdAt as
      | string
      | undefined;

    const subscription = buildActiveSubscriptionDoc({
      userId: decoded.uid,
      email: decoded.email ?? "",
      data: payload.data,
      existingCreatedAt,
    });

    await docRef.set(subscription, {merge: true});
    res.status(200).json({subscription});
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
    const amount =
      typeof req.body?.amount === "number"
        ? req.body.amount
        : DEFAULT_PLAN_AMOUNT;
    const planCode =
      typeof req.body?.planCode === "string" && req.body.planCode.trim()
        ? req.body.planCode.trim()
        : DEFAULT_PLAN_CODE;
    const reference =
      typeof req.body?.reference === "string" && req.body.reference.trim()
        ? req.body.reference.trim()
        : `SH_${Date.now()}`;
    const callbackUrl =
      typeof req.body?.callbackUrl === "string" && req.body.callbackUrl.trim()
        ? req.body.callbackUrl.trim()
        : "https://standard.paystack.co/close";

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
          amount,
          plan: planCode,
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
    const snap = await docRef.get();
    const existingCode = snap.data()?.subscriptionCode as string | undefined;
    const code =
      typeof req.body?.code === "string" && req.body.code.trim()
        ? req.body.code.trim()
        : existingCode ?? "";
    const token =
      typeof req.body?.token === "string" ? req.body.token.trim() : "";

    if (!code) {
      res.status(400).json({error: "Subscription code is required"});
      return;
    }

    const body: Record<string, string> = {code};
    if (token) {
      body.token = token;
    }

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
    const storedCode = snap.data()?.subscriptionCode as string | undefined;
    const code =
      storedCode ??
      (typeof req.body?.code === "string" ? req.body.code.trim() : "");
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
