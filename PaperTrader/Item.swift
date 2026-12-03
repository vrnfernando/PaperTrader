//
//  Item.swift
//  PaperTrader
//
//  Created by Vishwa Fernando on 2026-12-03.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
