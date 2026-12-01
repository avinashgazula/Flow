import { cronJobs } from "convex/server";
import { internal } from "./_generated/api";

const crons = cronJobs();
crons.daily("delete expired rate-limit counters", { hourUTC: 3, minuteUTC: 19 }, internal.storage.expireRateLimits, {});
export default crons;
