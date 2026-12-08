package com.vkant.habit_tracker

import java.util.Calendar
import java.util.TimeZone

data class Mood(val mood: String, val line: String)
data class DayWindow(val start: Long, val end: Long, val isWorkDay: Boolean)

/** Recurring local wall times; the weekday belongs to the day the window starts. */
fun nudgeWindow(now: Long, startMinute: Int, endMinute: Int, workDays: Set<Int>): DayWindow {
    fun window(offset: Int): DayWindow {
        val day = Calendar.getInstance().apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            add(Calendar.DAY_OF_MONTH, offset)
        }
        fun at(minutes: Int): Long = (day.clone() as Calendar).apply {
            add(Calendar.DAY_OF_MONTH, minutes / 1440)
            set(Calendar.HOUR_OF_DAY, minutes % 1440 / 60)
            set(Calendar.MINUTE, minutes % 60)
        }.timeInMillis
        val end = if (endMinute <= startMinute) endMinute + 1440 else endMinute
        return DayWindow(at(startMinute), at(end), (day.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1 in workDays)
    }
    val previous = window(-1)
    return if (now >= previous.start && now < previous.end) previous else window(0)
}

const val IDLE_MINUTES = 270

fun idleFrom(now: Long, lastActive: Long, start: Long): Long {
    val day = Calendar.getInstance().apply {
        timeInMillis = now
        if (get(Calendar.HOUR_OF_DAY) < 4) add(Calendar.DAY_OF_MONTH, -1)
        set(Calendar.HOUR_OF_DAY, 4); set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }
    if (lastActive >= day.timeInMillis && lastActive > 0) return lastActive
    val noon = (day.clone() as Calendar).apply { set(Calendar.HOUR_OF_DAY, 12) }.timeInMillis
    return maxOf(start, noon)
}

/** Keep identical to civ.dart troubleDue; the same CSV vectors check both implementations. */
fun troubleDue(now: Long, lastActive: Long, start: Long, end: Long, workDay: Boolean,
               focusUntil: Long, restUntil: Long): Boolean =
    workDay && now >= start && now < end && now >= restUntil &&
        !(focusUntil > 0 && now < focusUntil + 120 * 60000L) &&
        now - idleFrom(now, lastActive, start) >= IDLE_MINUTES * 60000L

fun troubleKind(day: Long): Int = ((day % 4 + 4) % 4).toInt()

fun troubleDay(start: Long): Long {
    val local = Calendar.getInstance().apply { timeInMillis = start }
    if (local.get(Calendar.HOUR_OF_DAY) < 4) local.add(Calendar.DAY_OF_MONTH, -1)
    return Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
        clear(); set(local.get(Calendar.YEAR), local.get(Calendar.MONTH), local.get(Calendar.DAY_OF_MONTH))
    }.timeInMillis / 86400000L
}

/** Matches the village's single waiting trouble without changing any world state. */
fun nudgeMood(now: Long, lastActive: Long, dayStart: Long, dayEnd: Long,
              isWorkDay: Boolean, focusUntil: Long, seed: Long, restUntil: Long = 0, pendingDay: Long? = null,
              focusActive: Boolean = false): Mood {
    if (now < restUntil && (focusUntil == 0L || now >= focusUntil)) return Mood("calm", "Break. You earned it. The goat agrees.")
    val busy = focusActive || focusUntil > 0 && now < focusUntil + 2 * 60 * 60 * 1000L
    val today = Calendar.getInstance().apply {
        timeInMillis = now
        set(Calendar.HOUR_OF_DAY, 4); set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        if (timeInMillis > now) add(Calendar.DAY_OF_MONTH, -1)
    }.timeInMillis
    val recent = lastActive > 0 && lastActive <= now && now - lastActive < IDLE_MINUTES * 60000L
    val outside = now < dayStart || now >= dayEnd
    val late = recent && (outside || lastActive < today)
    val idle = (now - if (late) lastActive else idleFrom(now, lastActive, dayStart)) / 60000
    val trouble = listOf("fire", "flood", "goats", "crane")[troubleKind(pendingDay ?: troubleDay(dayStart))]
    val mood = when {
        busy -> "calm"
        outside && !recent -> "asleep"
        late && idle < 30 -> "party"
        late && idle < 90 -> "calm"
        late -> "bored"
        pendingDay != null && isWorkDay -> trouble
        idle < 30 && lastActive >= today && lastActive <= now && lastActive > 0 -> "party"
        idle < 90 -> "calm"
        idle < 180 || !isWorkDay -> "bored"
        idle < IDLE_MINUTES -> "judging"
        troubleDue(now, lastActive, dayStart, dayEnd, isWorkDay, focusUntil, restUntil) -> trouble
        else -> "judging"
    }
    val lines = when {
        busy -> listOf("Shh. You are building. Why are you looking here?", "Phone down. Bricks up.")
        mood == "party" -> listOf("Did you see that? We have a ROOF.", "Somebody give that human a biscuit.", "We named a goat after you.")
        mood == "calm" -> listOf("Carry on. We are only watching a little.", "Hammering. Waiting. Hammering.", "Next brick is yours.")
        mood == "bored" -> listOf("We have counted all the trees. Twice.", "The hut has half a roof. It is fine. It only rains on me.", "Remember us?")
        mood == "judging" -> listOf("Oh, so the phone works.", "We are not angry. We are just standing here. All of us.", "The goat got more done today.")
        mood == "fire" -> listOf("The village is on fire. 10 minutes puts it out.", "Bring water. Or 10 minutes of work.", "Everything is fine. EVERYTHING IS FINE.")
        mood == "flood" -> listOf("Bring a boat. Or 10 minutes.", "The hut is now a houseboat.")
        mood == "goats" -> listOf("The goats have unionised. 10 minutes ends the strike.", "They ate the roof. ALL of it.")
        mood == "crane" -> listOf("It was like that when we got here. 10 minutes fixes it.", "Nobody panic. Except the crane.")
        else -> listOf("Zzz. Go to bed, human.", "Closed. Come back with the sun.")
    }
    return Mood(mood, lines[((seed % lines.size + lines.size) % lines.size).toInt()])
}
