// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {console} from "forge-std/console.sol";
import {Chains} from "../script/lib/Chains.sol";
import {ZknoxPoseidon} from "../script/lib/ZknoxPoseidon.sol";
import {DeployRailgun} from "../script/DeployRailgun.s.sol";

import {
    IEntryPoint
} from "@account-abstraction/contracts/interfaces/IEntryPoint.sol";
import {
    IUniswapV3Factory
} from "@uniswap/v3-core/contracts/interfaces/IUniswapV3Factory.sol";
import {PrivacyPaymaster} from "../contracts/PrivacyPaymaster.sol";

import {
    IRailgunSmartWallet
} from "../contracts/fee_adapters/railgun/interfaces/IRailgunSmartWallet.sol";
import {
    RailgunFeeAdapter
} from "../contracts/fee_adapters/railgun/RailgunFeeAdapter.sol";
import {
    Transaction,
    CommitmentPreimage,
    TokenData,
    TokenType
} from "../contracts/fee_adapters/railgun/Globals.sol";
import {RailgunFixtures} from "./fixtures/RailgunFixtures.sol";
import {PoseidonT3, IPoseidonT3} from "ZKNOX-Poseidons/PoseidonT3.sol";
import {PoseidonT4, IPoseidonT4} from "ZKNOX-Poseidons/PoseidonT4.sol";
import {PoseidonT3BLS12381} from "ZKNOX-Poseidons/PoseidonT3BLS12381.sol";

/// Exposes the fee commitment computed by the adapter.
contract RailgunFeeAdapterHarness is RailgunFeeAdapter {
    constructor(
        IRailgunSmartWallet _railgunSmartWallet,
        bytes32 _masterPublicKey,
        IPoseidonT3 _poseidonT3,
        IPoseidonT4 _poseidonT4
    )
        RailgunFeeAdapter(
            _railgunSmartWallet,
            _masterPublicKey,
            _poseidonT3,
            _poseidonT4
        )
    {}

    function hashCommitment(
        bytes32 masterPublicKey,
        bytes16 random,
        address asset,
        uint120 value
    ) external view returns (bytes32) {
        return _hashCommitment(masterPublicKey, random, asset, value);
    }
}

/// Answers the paymaster's IEntryPoint interface check, nothing else.
contract EntryPointStub {
    function supportsInterface(bytes4) external pure returns (bool) {
        return true;
    }
}

/// No RPC needed.
contract RailgunPoseidonTest is Test {
    IPoseidonT3 internal t3;
    IPoseidonT4 internal t4;
    bytes32 internal masterPublicKey;
    RailgunFeeAdapterHarness internal harness;

    function setUp() public {
        t3 = IPoseidonT3(address(new PoseidonT3()));
        t4 = IPoseidonT4(address(new PoseidonT4()));
        masterPublicKey = Chains.readBytes32(
            "protocols.railgun",
            "master_public_key"
        );
        harness = new RailgunFeeAdapterHarness(
            IRailgunSmartWallet(address(0xBEEF)),
            masterPublicKey,
            t3,
            t4
        );
    }

    /// The fee commitment recomputed with the ZKNOX hashers is the one the fixture's real
    /// Railgun transaction (Sepolia, proof included) carries for the paymaster.
    function test_feeCommitmentInFixture() public view {
        bytes32 expected = harness.hashCommitment(
            masterPublicKey,
            RailgunFixtures.loadRandom(),
            RailgunFixtures.loadAsset(),
            RailgunFixtures.loadValue()
        );
        Transaction memory t = RailgunFixtures.loadTransaction();
        bool found = false;
        for (uint256 i = 0; i < t.commitments.length; i++) {
            if (t.commitments[i] == expected) found = true;
        }
        assertTrue(found, "fee commitment not in fixture transaction");
    }

    /// The bytecode deployed by the deploy script (raw artifact through CREATE2) is the one the
    /// tests deploy with `new`.
    function test_artifactsMatchSource() public {
        address a3 = _create(ZknoxPoseidon.initCode("PoseidonT3"));
        address a4 = _create(ZknoxPoseidon.initCode("PoseidonT4"));
        assertEq(a3.code, address(t3).code);
        assertEq(a4.code, address(t4).code);
    }

    /// Same ABI, other field: caught by the test vector.
    function test_constructorRejectsWrongPoseidon() public {
        address bls = address(new PoseidonT3BLS12381());
        vm.expectRevert(
            abi.encodeWithSelector(
                RailgunFeeAdapter.InvalidPoseidon.selector,
                bls
            )
        );
        new RailgunFeeAdapter(
            IRailgunSmartWallet(address(0xBEEF)),
            masterPublicKey,
            IPoseidonT3(bls),
            t4
        );
    }

    /// The hashers reject the other width's selector.
    function test_constructorRejectsSwappedPoseidon() public {
        vm.expectRevert();
        new RailgunFeeAdapter(
            IRailgunSmartWallet(address(0xBEEF)),
            masterPublicKey,
            IPoseidonT3(address(t4)),
            IPoseidonT4(address(t3))
        );
    }

    function test_constructorRejectsMissingPoseidon() public {
        vm.expectRevert();
        new RailgunFeeAdapter(
            IRailgunSmartWallet(address(0xBEEF)),
            masterPublicKey,
            t3,
            IPoseidonT4(address(0xCAFE))
        );
    }

    /// The deploy script puts the hashers at their CREATE2 addresses, reuses them on a second
    /// run, and approves the adapter.
    function test_deployScript() public {
        uint256 pk = 0xA11CE;
        address owner = vm.addr(pk);
        IEntryPoint entryPoint = IEntryPoint(address(new EntryPointStub()));
        vm.prank(owner);
        PrivacyPaymaster paymaster = new PrivacyPaymaster(
            entryPoint,
            IUniswapV3Factory(address(0)),
            address(0x1234),
            300
        );
        DeployRailgun script = new DeployRailgun();

        RailgunFeeAdapter a = RailgunFeeAdapter(
            script.deploy(
                address(paymaster),
                address(0xBEEF),
                masterPublicKey,
                pk
            )
        );
        assertEq(
            address(a.POSEIDON_T3()),
            ZknoxPoseidon.predict("PoseidonT3")
        );
        assertEq(
            address(a.POSEIDON_T4()),
            ZknoxPoseidon.predict("PoseidonT4")
        );
        assertTrue(paymaster.approvedAdapters(address(a)));

        RailgunFeeAdapter b = RailgunFeeAdapter(
            script.deploy(
                address(paymaster),
                address(0xBEEF),
                masterPublicKey,
                pk
            )
        );
        assertEq(address(b.POSEIDON_T3()), address(a.POSEIDON_T3()));
        assertEq(address(b.POSEIDON_T4()), address(a.POSEIDON_T4()));
    }

    function _create(bytes memory code) internal returns (address addr) {
        assembly {
            addr := create(0, add(code, 0x20), mload(code))
        }
        require(addr != address(0), "create failed");
    }
}

/// Needs SEPOLIA_RPC_URL, like the other fork tests.
contract RailgunPoseidonForkTest is Test {
    IRailgunSmartWallet internal railgun;
    RailgunFeeAdapterHarness internal harness;

    function setUp() public {
        vm.createSelectFork(vm.rpcUrl("sepolia"), RailgunFixtures.FORK_BLOCK);
        railgun = IRailgunSmartWallet(
            Chains.readAddress("protocols.railgun", "smart_wallet")
        );
        harness = new RailgunFeeAdapterHarness(
            railgun,
            Chains.readBytes32("protocols.railgun", "master_public_key"),
            IPoseidonT3(address(new PoseidonT3())),
            IPoseidonT4(address(new PoseidonT4()))
        );
    }

    function _railgunCommitment(
        bytes32 masterPublicKey,
        bytes16 random,
        address asset,
        uint120 value
    ) internal view returns (bytes32) {
        bytes32 npk = railgun.hashLeftRight(
            masterPublicKey,
            bytes32(uint256(uint128(random)))
        );
        return
            railgun.hashCommitment(
                CommitmentPreimage({
                    npk: npk,
                    token: TokenData({
                        tokenType: TokenType.ERC20,
                        tokenAddress: asset,
                        tokenSubID: 0
                    }),
                    value: value
                })
            );
    }

    /// Same digest as the deployed Railgun contract, on any input.
    function testFuzz_matchesRailgun(
        bytes32 masterPublicKey,
        bytes16 random,
        address asset,
        uint120 value
    ) public view {
        assertEq(
            harness.hashCommitment(masterPublicKey, random, asset, value),
            _railgunCommitment(masterPublicKey, random, asset, value)
        );
    }

    /// Gas of the fee commitment: Railgun proxy (previous adapter) vs ZKNOX hashers. Each path
    /// starts cold on its own contracts.
    function test_gas() public view {
        bytes32 mpk = Chains.readBytes32(
            "protocols.railgun",
            "master_public_key"
        );
        bytes16 random = RailgunFixtures.loadRandom();
        address asset = RailgunFixtures.loadAsset();
        uint120 value = RailgunFixtures.loadValue();

        uint256 g = gasleft();
        bytes32 viaRailgun = _railgunCommitment(mpk, random, asset, value);
        uint256 gasRailgun = g - gasleft();

        g = gasleft();
        bytes32 viaZknox = harness.hashCommitment(mpk, random, asset, value);
        uint256 gasZknox = g - gasleft();

        assertEq(viaZknox, viaRailgun);
        console.log("fee commitment via Railgun proxy:", gasRailgun);
        console.log("fee commitment via ZKNOX Poseidon:", gasZknox);
        assertLt(gasZknox, gasRailgun);
    }
}
