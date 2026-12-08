package com.vkant.habit_tracker

fun main() {
    val wall = 1_800_000_000_000L
    val elapsed = 500_000L
    val end = guardDeadline(wall + MAX_GUARD_MS, wall, elapsed)
    check(end == elapsed + MAX_GUARD_MS)
    check(guardDeadline(wall + MAX_GUARD_MS + 1, wall, elapsed) == 0L)
    check(guardDeadline(wall, wall, elapsed) == 0L)
    check(guardDeadline(wall - 1, wall, elapsed) == 0L)
    check(guardDeadline(Long.MAX_VALUE, wall, elapsed) == 0L)
    check(guardDeadline(wall + 1, wall, Long.MAX_VALUE) == 0L)
    // Neither a wall-clock rollback nor a forward jump changes the stored elapsed deadline.
    for (changedWall in listOf(wall - 86_400_000, wall + 86_400_000)) {
        check(guardLeft(end, 7, elapsed + 60_000, 7) == MAX_GUARD_MS - 60_000)
        check(guardDeadline(changedWall, wall, elapsed) == 0L)
    }
    check(guardLeft(end, 7, end, 7) == 0L)
    check(guardLeft(end, 7, end + 1, 7) == 0L)
    check(guardLeft(end, 7, 0, 8) == 0L)
    check(guardLeft(end, -1, elapsed, -1) == 0L)
    check(guardLeft(end + 1, 7, elapsed, 7) == 0L)
    check(freshGo(elapsed, 7, elapsed + 9_999, 7))
    check(!freshGo(elapsed, 7, elapsed + 10_000, 7))
    check(!freshGo(elapsed, 7, elapsed - 1, 7))
    check(!freshGo(elapsed, 7, elapsed, 8))
    println("Deadline checks passed")
}
