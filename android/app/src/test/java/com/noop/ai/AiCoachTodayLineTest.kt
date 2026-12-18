package com.noop.ai

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime

/**
 * The Coach context starts with today's date. Without it the model guessed the weekday and year from
 * the dated rows and got both wrong. The expected strings are the stdout of the Swift twin
 * `AICoachEngine.todayLine`, compiled standalone, so the two platforms send the same line.
 */
class AiCoachTodayLineTest {

    private fun line(ts: Long, zone: String): String =
        AiCoach.todayLine(ZonedDateTime.ofInstant(Instant.ofEpochSecond(ts), ZoneId.of(zone)))

    private val tail = "A row dated today is still in progress, so its effort, steps and energy are partial."

    @Test
    fun dateWeekdayTimeAndOffsetMatchTheSwiftTwin() {
        assertEquals("Today is Saturday 19 December 2026, local time 08:34 (UTC+11:00). $tail",
            line(1797629640, "Australia/Sydney"))
        assertEquals("Today is Friday 18 December 2026, local time 21:34 (UTC+00:00). $tail",
            line(1797629640, "UTC"))
        assertEquals("Today is Friday 18 December 2026, local time 13:34 (UTC-08:00). $tail",
            line(1797629640, "America/Los_Angeles"))
        assertEquals("Today is Tuesday 31 December 2024, local time 23:59 (UTC+00:00). $tail",
            line(1735689599, "Europe/London"))
        assertEquals("Today is Thursday 29 February 2024, local time 05:30 (UTC+05:30). $tail",
            line(1709164800, "Asia/Kolkata"))
    }
}
