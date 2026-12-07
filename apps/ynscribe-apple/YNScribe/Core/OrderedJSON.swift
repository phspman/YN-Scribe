//
//  OrderedJSON.swift
//  YN Scribe
//
//  An Encoder that keeps keys in the order they were encoded and prints the
//  text exactly as the web version's JSON.stringify(value, null, 2) does, so a
//  .ynscribe file saved here diffs cleanly against one saved by the web app.
//  (JSONEncoder reorders keys and writes "key" : value.)
//

import Foundation

enum OrderedJSON {
    /// `value` as JSON text: two-space indent, keys in encoding order, no trailing newline.
    static func encode<T: Encodable>(_ value: T) throws -> String {
        let root = Slot()
        try OrderedEncoder(slot: root, codingPath: []).encodeValue(value)
        var out = ""
        write(root.value, indent: 0, into: &out)
        return out
    }

    // MARK: Tree

    fileprivate final class Slot { var value: Value = .null }
    fileprivate final class ObjectRef { var keys: [String] = []; var slots: [String: Slot] = [:] }
    fileprivate final class ArrayRef { var items: [Slot] = [] }

    fileprivate enum Value {
        case null, bool(Bool), number(String), string(String), array(ArrayRef), object(ObjectRef)
    }

    // MARK: Printing (JSON.stringify(value, null, 2))

    private static func write(_ value: Value, indent: Int, into out: inout String) {
        switch value {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let n): out += n
        case .string(let s): writeString(s, into: &out)
        case .array(let a):
            if a.items.isEmpty { out += "[]"; return }
            let pad = String(repeating: " ", count: indent + 2)
            out += "[\n"
            for (i, slot) in a.items.enumerated() {
                out += pad
                write(slot.value, indent: indent + 2, into: &out)
                out += i == a.items.count - 1 ? "\n" : ",\n"
            }
            out += String(repeating: " ", count: indent) + "]"
        case .object(let o):
            if o.keys.isEmpty { out += "{}"; return }
            let pad = String(repeating: " ", count: indent + 2)
            out += "{\n"
            for (i, key) in o.keys.enumerated() {
                out += pad
                writeString(key, into: &out)
                out += ": "
                write(o.slots[key]!.value, indent: indent + 2, into: &out)
                out += i == o.keys.count - 1 ? "\n" : ",\n"
            }
            out += String(repeating: " ", count: indent) + "}"
        }
    }

    private static func writeString(_ s: String, into out: inout String) {
        out += "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 {
                    out += String(format: "\\u%04x", u.value)
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
        out += "\""
    }

    /// A number as JavaScript prints it: integral values without ".0", NaN and infinity as null.
    fileprivate static func number(_ d: Double) -> Value {
        guard d.isFinite else { return .null }
        if d == d.rounded(), abs(d) < 1e15 { return .number(String(Int64(d))) }
        return .number("\(d)")
    }

    // MARK: Encoder

    fileprivate struct OrderedEncoder: Encoder {
        let slot: Slot
        var codingPath: [CodingKey]
        var userInfo: [CodingUserInfoKey: Any] { [:] }

        func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
            let object: ObjectRef
            if case .object(let existing) = slot.value { object = existing } else {
                object = ObjectRef()
                slot.value = .object(object)
            }
            return KeyedEncodingContainer(Keyed<Key>(object: object, codingPath: codingPath))
        }

        func unkeyedContainer() -> UnkeyedEncodingContainer {
            let array: ArrayRef
            if case .array(let existing) = slot.value { array = existing } else {
                array = ArrayRef()
                slot.value = .array(array)
            }
            return Unkeyed(array: array, codingPath: codingPath)
        }

        func singleValueContainer() -> SingleValueEncodingContainer { Single(slot: slot, codingPath: codingPath) }

        func encodeValue(_ value: Encodable) throws {
            switch value {
            case let b as Bool: slot.value = .bool(b)
            case let s as String: slot.value = .string(s)
            case let i as Int: slot.value = .number(String(i))
            case let i as Int64: slot.value = .number(String(i))
            case let i as Int32: slot.value = .number(String(i))
            case let i as UInt: slot.value = .number(String(i))
            case let d as Double: slot.value = OrderedJSON.number(d)
            case let f as Float: slot.value = OrderedJSON.number(Double(f))
            default: try value.encode(to: self)
            }
        }
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int?
        init(stringValue: String) { self.stringValue = stringValue }
        init(intValue: Int) { stringValue = "\(intValue)"; self.intValue = intValue }
    }

    private struct Keyed<Key: CodingKey>: KeyedEncodingContainerProtocol {
        let object: ObjectRef
        var codingPath: [CodingKey]

        private func slot(_ key: CodingKey) -> Slot {
            if let s = object.slots[key.stringValue] { return s }
            let s = Slot()
            object.keys.append(key.stringValue)
            object.slots[key.stringValue] = s
            return s
        }

        mutating func encodeNil(forKey key: Key) throws { slot(key).value = .null }

        mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
            try OrderedEncoder(slot: slot(key), codingPath: codingPath + [key]).encodeValue(value)
        }

        mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
            OrderedEncoder(slot: slot(key), codingPath: codingPath + [key]).container(keyedBy: keyType)
        }

        mutating func nestedUnkeyedContainer(forKey key: Key) -> UnkeyedEncodingContainer {
            OrderedEncoder(slot: slot(key), codingPath: codingPath + [key]).unkeyedContainer()
        }

        mutating func superEncoder() -> Encoder {
            OrderedEncoder(slot: slot(AnyKey(stringValue: "super")), codingPath: codingPath)
        }

        mutating func superEncoder(forKey key: Key) -> Encoder {
            OrderedEncoder(slot: slot(key), codingPath: codingPath + [key])
        }
    }

    private struct Unkeyed: UnkeyedEncodingContainer {
        let array: ArrayRef
        var codingPath: [CodingKey]
        var count: Int { array.items.count }

        private func next() -> (Slot, [CodingKey]) {
            let s = Slot()
            let path = codingPath + [AnyKey(intValue: array.items.count)]
            array.items.append(s)
            return (s, path)
        }

        mutating func encodeNil() throws { _ = next() }

        mutating func encode<T: Encodable>(_ value: T) throws {
            let (s, path) = next()
            try OrderedEncoder(slot: s, codingPath: path).encodeValue(value)
        }

        mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
            let (s, path) = next()
            return OrderedEncoder(slot: s, codingPath: path).container(keyedBy: keyType)
        }

        mutating func nestedUnkeyedContainer() -> UnkeyedEncodingContainer {
            let (s, path) = next()
            return OrderedEncoder(slot: s, codingPath: path).unkeyedContainer()
        }

        mutating func superEncoder() -> Encoder {
            let (s, path) = next()
            return OrderedEncoder(slot: s, codingPath: path)
        }
    }

    private struct Single: SingleValueEncodingContainer {
        let slot: Slot
        var codingPath: [CodingKey]

        mutating func encodeNil() throws { slot.value = .null }

        mutating func encode<T: Encodable>(_ value: T) throws {
            try OrderedEncoder(slot: slot, codingPath: codingPath).encodeValue(value)
        }
    }
}
