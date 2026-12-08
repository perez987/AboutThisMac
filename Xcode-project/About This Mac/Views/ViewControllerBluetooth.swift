//
//  ViewControllerBluetooth.swift
//  About This Mac
//
//  Created by iTGemini on 01.12.2026.
//

import Cocoa
import SwiftUI

class ViewControllerBluetooth: NSViewController {

    private var hostingController: NSHostingController<BluetoothView>?

    override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        self.view.autoresizingMask = [.width, .height]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let bluetoothSwiftUIView = BluetoothView()
        let hosting = NSHostingController(rootView: bluetoothSwiftUIView)
        self.hostingController = hosting
        self.addChild(hosting)
        hosting.view.frame = self.view.bounds
        hosting.view.autoresizingMask = [.width, .height]
        self.view.addSubview(hosting.view)
    }
}
