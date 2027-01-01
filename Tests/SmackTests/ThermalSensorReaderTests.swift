import Testing
@testable import Smack

@Test func thermalSensorsCollapseDuplicatesKeepingHottest() {
    let collapsed = ThermalSensorReader.collapse([
        TemperatureSensor(name: "PMU tdie", celsius: 40),
        TemperatureSensor(name: "PMU tdie", celsius: 55),
        TemperatureSensor(name: "NAND", celsius: 30)
    ])
    #expect(collapsed == [TemperatureSensor(name: "NAND", celsius: 30), TemperatureSensor(name: "PMU tdie", celsius: 55)])
}

@Test func thermalSensorReadNeverCrashesAndStaysPlausible() {
    for sensor in ThermalSensorReader().read() { #expect((1.0...150.0).contains(sensor.celsius)) }
}

@Test func sensorsThatDifferByNumberFormOneGroupHottestFirst() {
    let groups = TemperatureSensorGroup.groups([
        TemperatureSensor(name: "NAND CH0 temp", celsius: 39), TemperatureSensor(name: "PMU tdie1", celsius: 48),
        TemperatureSensor(name: "PMU tdie12", celsius: 71), TemperatureSensor(name: "gas gauge battery", celsius: 30)
    ])
    #expect(groups.map(\.name) == ["PMU tdie", "NAND CH temp", "gas gauge battery"])
    #expect(groups[0].sensors.map(\.name) == ["PMU tdie12", "PMU tdie1"])
    #expect(groups[0].hottest == 71)
}
