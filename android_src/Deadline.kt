package com.vkant.habit_tracker

const val MAX_GUARD_MS = 75 * 60 * 1000L

/** Wall time is used once, at an explicit start. It never extends an existing lock. */
fun guardDeadline(until: Long, wall: Long, elapsed: Long): Long {
    if (until <= wall || wall < 0 || elapsed < 0) return 0
    val duration = until - wall
    return if (duration in 1..MAX_GUARD_MS && elapsed <= Long.MAX_VALUE - duration) elapsed + duration else 0
}

fun guardLeft(deadline: Long, boot: Int, elapsed: Long, currentBoot: Int): Long {
    if (boot < 0 || boot != currentBoot || elapsed < 0 || deadline <= elapsed) return 0
    val left = deadline - elapsed
    return if (left in 1..MAX_GUARD_MS) left else 0
}

fun freshGo(at: Long, boot: Int, elapsed: Long, currentBoot: Int) =
    boot >= 0 && boot == currentBoot && at >= 0 && elapsed >= at && elapsed - at < 10_000
