//
//  VitalsApp.swift
//  Vitals
//
//  Created by Aadarsh Raj on 24/05/26.
//

import SwiftUI

@main
struct VitalsApp: App {
    var body: some Scene {
        MenuBarExtra("Vitals", systemImage: "cpu") {
            ContentView()
        }
        .menuBarExtraStyle(.window)
    }
}
