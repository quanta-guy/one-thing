package com.vkant.habit_tracker

import java.util.Calendar
import java.util.TimeZone
import java.io.File

fun main() {
    val previousZone = TimeZone.getDefault()
    TimeZone.setDefault(TimeZone.getTimeZone("UTC"))
    try {
        fun at(day: Int, hour: Int, minute: Int = 0): Long = Calendar.getInstance().apply {
            clear(); set(2026, Calendar.DECEMBER, day, hour, minute)
        }.timeInMillis
        val start = at(7, 9)
        val end = at(7, 23)
        val troubleNames = listOf("fire", "flood", "goats", "crane")
        val scene = troubleNames[troubleKind(troubleDay(start))]
        fun mood(minute: Int, last: Long = start, work: Boolean = true, until: Long = 0) =
            nudgeMood(start + minute * 60000L, last, start, end, work, until, 0).mood
        for ((minute, expected) in listOf(0 to "party", 29 to "party", 30 to "calm", 89 to "calm",
                90 to "bored", 179 to "bored", 180 to "judging", 269 to "judging", 270 to scene, 600 to scene)) {
            check(mood(minute) == expected) { "Threshold $minute" }
        }
        for (threshold in listOf(30, 90, 180, 270)) {
            check(nudgeMood(start + threshold * 60000L - 1, start, start, end, true, 0, 0).mood == mood(threshold - 1))
        }
        check(mood(0, last = 0) == "calm")
        check(mood(29, last = at(6, 20)) == "calm")
        check(mood(270, last = 0) == "bored")
        check(mood(449, last = 0) == "judging")
        check(mood(450, last = 0) == scene)
        check(mood(0, last = at(7, 8, 50)) == "party")
        for (minute in listOf(90, 179, 180, 269, 270, 600)) check(mood(minute, work = false) == "bored")
        check(mood(29, work = false) == "party")
        check(mood(30, work = false) == "calm")
        check(nudgeMood(start - 1, 0, start, end, true, 0, 0).mood == "asleep")
        check(nudgeMood(end, start, start, end, true, 0, 0).mood == "asleep")
        val until = at(7, 10)
        check(mood(0, until = until) == "calm")
        check(nudgeMood(until + 7200000 - 1, 0, start, end, true, until, 0).line.startsWith("Shh."))
        check(nudgeMood(until + 7200000, 0, start, end, true, until, 0).mood == "calm")
        check(nudgeMood(end, 0, start, end, true, until, 0, focusActive = true).mood == "calm")
        check(nudgeMood(end, 0, start, end, true, end, 1).line == "Phone down. Bricks up.")
        val restUntil = until + 5 * 60000L
        check(nudgeMood(until - 1, 0, start, end, true, until, 0, restUntil).line.startsWith("Shh."))
        for (time in listOf(until, restUntil - 1)) {
            check(nudgeMood(time, 0, start, end, true, until, 0, restUntil) == Mood("calm", "Break. You earned it. The goat agrees."))
            check(nudgeMood(time, 0, start, end, true, 0, 0, restUntil).line == "Break. You earned it. The goat agrees.")
        }
        check(nudgeMood(restUntil, 0, start, end, true, 0, 0, restUntil).line != "Break. You earned it. The goat agrees.")
        check(nudgeMood(end, 0, start, end, false, 0, 0, end + 1).line == "Break. You earned it. The goat agrees.")
        val off = nudgeWindow(at(13, 14), 540, 1260, setOf(1, 2, 3, 4, 5))
        check(!off.isWorkDay)
        val night = nudgeWindow(at(8, 1), 1320, 120, setOf(1))
        check(night == DayWindow(at(7, 22), at(8, 2), true))
        check(nudgeWindow(at(8, 1), 1320, 1560, setOf(1)) == night)
        check(nudgeMood(at(8, 1), at(7, 23), night.start, night.end, true, 0, 0).mood == "bored")
        val next = nudgeWindow(at(8, 2), 1320, 120, setOf(1))
        check(nudgeMood(at(8, 2), 0, next.start, next.end, next.isWorkDay, 0, 0).mood == "asleep")
        val weekLater = nudgeWindow(at(14, 14), 540, 1260, setOf(1))
        check(weekLater == DayWindow(at(14, 9), at(14, 21), true))
        check(nudgeMood(at(14, 14), start, weekLater.start, weekLater.end, true, 0, 0).mood == "bored")
        // An early check-in starts the idle clock immediately, even before the plan.
        check(nudgeMood(at(7, 8, 50), at(7, 8, 45), start, end, true, 0, 0).mood == "party")
        check(troubleDue(at(7, 13, 15), at(7, 8, 45), start, end, true, 0, 0))
        check(!troubleDue(at(7, 13, 14), at(7, 8, 45), start, end, true, 0, 0))
        for ((time, expected) in listOf(at(7, 23, 10) to "party", at(7, 23, 30) to "calm",
                at(8, 0, 30) to "bored", at(8, 3, 29) to "bored", at(8, 3, 30) to "asleep")) {
            val window = nudgeWindow(time, 540, 1380, setOf(1, 2, 3, 4, 5, 6))
            check(nudgeMood(time, at(7, 23), window.start, window.end, window.isWorkDay, 0, 0).mood == expected)
            check(!troubleDue(time, at(7, 23), window.start, window.end, window.isWorkDay, 0, 0))
        }
        // The 4 am day rollover must not put recently active robots to sleep.
        for ((time, expected) in listOf(at(8, 4, 10) to "calm", at(8, 5) to "bored", at(8, 7, 59) to "bored",
                at(8, 8) to "asleep")) {
            val window = nudgeWindow(time, 540, 1380, setOf(1, 2, 3, 4, 5, 6))
            check(nudgeMood(time, at(8, 3, 30), window.start, window.end, window.isWorkDay, 0, 0).mood == expected)
        }
        val vectors = listOf(File("app_test/trouble_vectors.csv"), File("test/trouble_vectors.csv")).first { it.exists() }
        for (line in vectors.readLines().drop(1)) {
            val v = line.split(',').map { it.toLong() }
            check(troubleDue(v[0], v[1], v[2], v[3], v[4] == 1L, v[5], v[6]) == (v[7] == 1L)) { line }
            check(troubleKind(v[8]) == v[9].toInt()) { line }
            check(idleFrom(v[0], v[1], v[2]) == v[10]) { line }
        }
        for (kind in 0..3) {
            val day = 20800L + kind
            val mood = nudgeMood(at(7, 14), start, start, end, true, 0, 0, 0, day)
            check(mood.mood == troubleNames[kind])
            val next = nudgeMood(at(7, 14), start, start, end, true, 0, 1, 0, day)
            check(mood.line != next.line)
            check(nudgeMood(at(7, 14), start, start, end, false, 0, 0, 0, day).mood == "bored")
        }
        val seed = start / 1800000
        check(nudgeMood(start, start, start, end, true, 0, seed) == nudgeMood(start, start, start, end, true, 0, seed))
        check(nudgeMood(start, start, start, end, true, 0, seed).line != nudgeMood(start, start, start, end, true, 0, seed + 1).line)
        check(nudgeMood(start, start, start, end, true, 0, -1).line == "We named a goat after you.")
        // Calendar arithmetic follows wall times across both daylight saving transitions.
        TimeZone.setDefault(TimeZone.getTimeZone("America/New_York"))
        for ((month, day) in listOf(Calendar.MARCH to 8, Calendar.NOVEMBER to 1)) {
            val now = Calendar.getInstance().apply { clear(); set(2026, month, day, 12, 0) }.timeInMillis
            val window = nudgeWindow(now, 540, 1260, emptySet())
            check(Calendar.getInstance().apply { timeInMillis = window.start }.get(Calendar.HOUR_OF_DAY) == 9)
            check(Calendar.getInstance().apply { timeInMillis = window.end }.get(Calendar.HOUR_OF_DAY) == 21)
        }
        println("Mood checks passed")
    } finally {
        TimeZone.setDefault(previousZone)
    }
}
