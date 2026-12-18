import Foundation

// A piano key is a single physical actuator, not independent MIDI voices.
// Keep musical attack times; create an explicit, non-overlapping gate per key.
struct MechanicalPlanner {
    struct Note {
        var start: Double
        var end: Double
        var pitch: UInt8
        var velocity: UInt8
        var channel: UInt8
    }
    struct Pedal {
        var time: Double
        var value: UInt8
        var channel: UInt8
    }
    typealias Event = (Double, UInt8, UInt8, UInt8)
    struct Plan {
        var events: [Event]
        var extended = 0
        var shortened = 0
        var coalesced = 0
        var constrained = 0
    }
    static func build(notes: [Note], pedals: [Pedal], speed: Double,
                      minimumHold: Double, releaseGap: Double,
                      fixedVelocity: Bool, includePedal: Bool) -> Plan {
        let tempo = max(0.25, min(2, speed))
        let hold = max(0, minimumHold)
        let gap = max(0, releaseGap)
        var plan = Plan(events: [])
        // Flatten channels only here, after preserving each source span. Merge exact
        // simultaneous unisons; a single key cannot play two attacks at the same instant.
        for (pitch, spans) in Dictionary(grouping: notes, by: { $0.pitch }) {
            var unique: [Note] = []
            for span in spans.sorted(by: { $0.start < $1.start }) {
                if let last = unique.indices.last, unique[last].start == span.start {
                    unique[last].end = max(unique[last].end, span.end)
                    unique[last].velocity = max(unique[last].velocity, span.velocity)
                    plan.coalesced += 1
                } else { unique.append(span) }
            }
            for i in unique.indices {
                let span = unique[i]
                let start = span.start / tempo
                let originalEnd = span.end / tempo
                var end = max(originalEnd, start + hold)
                if i + 1 < unique.count {
                    let next = unique[i + 1].start / tempo
                    // If the score repeats very quickly, preserve the next attack and
                    // reserve up to one third of the available interval for key release.
                    let recovery = min(gap, (next - start) / 3)
                    end = min(end, next - recovery)
                    if end - start + 0.000001 < hold { plan.constrained += 1 }
                }
                if end > originalEnd + 0.000001 { plan.extended += 1 }
                if end < originalEnd - 0.000001 { plan.shortened += 1 }
                plan.events.append((start, pitch, fixedVelocity ? 75 : span.velocity, 0x90))
                plan.events.append((end, pitch, 0, 0x80))
            }
        }
        // Multiple source channels sharing the acoustic pedal must not release it
        // merely because one other channel has sent pedal-up.
        if includePedal {
            var values: [UInt8: UInt8] = [:]
            let ordered = pedals.enumerated().sorted {
                $0.element.time == $1.element.time ? $0.offset < $1.offset : $0.element.time < $1.element.time
            }.map { $0.element }
            var previous: UInt8 = 0
            var i = 0
            while i < ordered.count {
                let time = ordered[i].time
                while i < ordered.count && ordered[i].time == time {
                    values[ordered[i].channel] = ordered[i].value
                    i += 1
                }
                let value = values.values.max() ?? 0
                if value != previous {
                    plan.events.append((time / tempo, 64, value, 0xB0))
                    previous = value
                }
            }
        }
        func priority(_ status: UInt8) -> Int { status == 0xB0 ? 0 : (status == 0x80 ? 1 : 2) }
        plan.events.sort {
            if $0.0 != $1.0 { return $0.0 < $1.0 }
            if priority($0.3) != priority($1.3) { return priority($0.3) < priority($1.3) }
            return $0.1 < $1.1
        }
        return plan
    }
}
