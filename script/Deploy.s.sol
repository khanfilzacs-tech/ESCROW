// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/SimpleEscrow.sol";

contract DeployScript is Script {
    function run() external {
        vm.startBroadcast();
        new SimpleEscrow(
            0x38f7614e6AA06e7437fb6797F9A13e58F3D9dD35,
            0x694AA1769357215DE4FAC081bf1f309aDC325306
        );
        vm.stopBroadcast();
    }
}
