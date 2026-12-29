#!/usr/bin/env node
/**
 * Bootstrap or revoke the StreamHub Pro super-admin custom claim and
 * matching server-side `OWNER_LIFETIME_VIP` subscription document.
 *
 * Uses Application Default Credentials (GOOGLE_APPLICATION_CREDENTIALS or
 * `gcloud auth application-default login`). Never commits credentials.
 *
 * Usage:
 *   node tools/set_super_admin.mjs --email owner@example.com
 *   node tools/set_super_admin.mjs --uid <firebase-uid>
 *   node tools/set_super_admin.mjs --email owner@example.com --dry-run
 *   node tools/set_super_admin.mjs --email owner@example.com --no-subscription
 *   node tools/set_super_admin.mjs --email owner@example.com --revoke
 */

import fs from "node:fs";
import path from "node:path";
import {fileURLToPath} from "node:url";
import {createRequire} from "node:module";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "..");

const requireFromFunctions = createRequire(
  path.join(repoRoot, "functions", "package.json")
);
const admin = requireFromFunctions("firebase-admin");

const OWNER_PLAN_CODE = "OWNER_LIFETIME_VIP";
const OWNER_PLAN_NAME = "👑 Owner Lifetime VIP";
const OWNER_EXPIRY_ISO = "2099-12-31T23:59:59.000Z";

function parseArgs(argv) {
  const args = {
    email: null,
    uid: null,
    project: null,
    revoke: false,
    noSubscription: false,
    dryRun: false,
    help: false,
  };

  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (token === "--email" && i + 1 < argv.length) {
      args.email = argv[++i].trim();
    } else if (token === "--uid" && i + 1 < argv.length) {
      args.uid = argv[++i].trim();
    } else if (token === "--project" && i + 1 < argv.length) {
      args.project = argv[++i].trim();
    } else if (token === "--revoke") {
      args.revoke = true;
    } else if (token === "--no-subscription") {
      args.noSubscription = true;
    } else if (token === "--dry-run") {
      args.dryRun = true;
    } else if (token === "--help" || token === "-h") {
      args.help = true;
    } else {
      throw new Error(`Unknown or incomplete argument: ${token}`);
    }
  }

  return args;
}

function readDefaultProjectId() {
  const envProject =
    process.env.GOOGLE_CLOUD_PROJECT || process.env.GCLOUD_PROJECT;
  if (envProject && envProject.trim()) {
    return envProject.trim();
  }
  const firebasercPath = path.join(repoRoot, ".firebaserc");
  if (!fs.existsSync(firebasercPath)) {
    return null;
  }
  try {
    const parsed = JSON.parse(fs.readFileSync(firebasercPath, "utf8"));
    return parsed?.projects?.default?.trim() || null;
  } catch {
    return null;
  }
}

function printUsage() {
  console.log(`
StreamHub Pro Super-Admin Bootstrap Script

Usage:
  node tools/set_super_admin.mjs --email <email> [options]
  node tools/set_super_admin.mjs --uid <uid> [options]

Options:
  --project <id>      Firebase project ID (defaults to .firebaserc default)
  --revoke            Remove superAdmin claim and cancel owner VIP pass
  --no-subscription   Only update custom claims, skip subscription document
  --dry-run           Preview changes without modifying Firebase
  --help, -h          Show this help message
`.trim());
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.help) {
    printUsage();
    return;
  }

  if ((!args.email && !args.uid) || (args.email && args.uid)) {
    printUsage();
    process.exitCode = 1;
    throw new Error("Provide exactly one of --email or --uid.");
  }

  const projectId = args.project || readDefaultProjectId();
  if (!projectId) {
    throw new Error(
      "Could not determine Firebase project ID. Pass --project <id> or configure .firebaserc."
    );
  }

  if (!admin.apps.length) {
    admin.initializeApp({projectId});
  }

  const auth = admin.auth();
  const db = admin.firestore();

  const user = args.uid
    ? await auth.getUser(args.uid)
    : await auth.getUserByEmail(args.email);

  const existingClaims = user.customClaims ?? {};
  const nextClaims = {...existingClaims};

  if (args.revoke) {
    delete nextClaims.superAdmin;
    delete nextClaims.role;
  } else {
    nextClaims.superAdmin = true;
    nextClaims.role = "super_admin";
  }

  const subRef = db
    .collection("users")
    .doc(user.uid)
    .collection("subscription")
    .doc("current");

  const nowIso = new Date().toISOString();

  console.log(`Project:  ${projectId}`);
  console.log(`User UID: ${user.uid}`);
  console.log(`Email:    ${user.email ?? "(none)"}`);
  console.log(`Action:   ${args.revoke ? "REVOKE super admin" : "GRANT super admin"}`);
  console.log(`Claims:   ${JSON.stringify(existingClaims)} -> ${JSON.stringify(nextClaims)}`);

  if (args.dryRun) {
    console.log("Dry run enabled — no changes written.");
    return;
  }

  await auth.setCustomUserClaims(user.uid, nextClaims);
  console.log("Updated Firebase Auth custom claims.");

  if (!args.noSubscription) {
    const existingSubSnap = await subRef.get();
    const existingCreatedAt =
      typeof existingSubSnap.data()?.createdAt === "string"
        ? existingSubSnap.data().createdAt
        : nowIso;

    if (args.revoke) {
      await subRef.set(
        {
          userId: user.uid,
          email: user.email ?? "",
          status: "cancelled",
          tier: "free",
          planCode: existingSubSnap.data()?.planCode ?? OWNER_PLAN_CODE,
          planName: existingSubSnap.data()?.planName ?? "Free Tier",
          amount: 0,
          currency: "NGN",
          interval: "none",
          expiryDate: nowIso,
          updatedAt: nowIso,
          isAutoRenewing: false,
          createdAt: existingCreatedAt,
        },
        {merge: true}
      );
      console.log("Revoked owner VIP subscription document.");
    } else {
      await subRef.set({
        userId: user.uid,
        email: user.email ?? "",
        status: "active",
        tier: "premium",
        planCode: OWNER_PLAN_CODE,
        planName: OWNER_PLAN_NAME,
        amount: 0,
        currency: "NGN",
        interval: "lifetime",
        subscriptionCode: null,
        customerCode: null,
        reference: "owner_lifetime_bootstrap",
        startDate: nowIso,
        expiryDate: OWNER_EXPIRY_ISO,
        createdAt: existingCreatedAt,
        updatedAt: nowIso,
        isAutoRenewing: false,
      });
      console.log(`Granted ${OWNER_PLAN_CODE} subscription document.`);
    }
  }

  await db.collection("admin_audit_logs").add({
    actorUid: "cli_bootstrap",
    actorEmail: null,
    targetUid: user.uid,
    targetEmail: user.email ?? null,
    action: args.revoke ? "revoke_super_admin" : "grant_super_admin",
    source: "tools/set_super_admin.mjs",
    includeSubscription: !args.noSubscription,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  console.log("Recorded entry in admin_audit_logs.");
  console.log(
    "Done. Have the user sign out and sign back in (or call getIdTokenResult(true)) to refresh their token."
  );
}

main().catch((err) => {
  console.error("Error:", err instanceof Error ? err.message : String(err));
  process.exit(1);
});
