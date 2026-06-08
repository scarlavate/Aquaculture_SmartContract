// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

contract ColdChainTraceability {
    
    enum LifecyclePhase { Registered, HarvestLogged, InTransit, Arrived, QualityAuthenticated }

    struct ProductBatch {
        uint256 batchId;
        // NEW: The Cryptographic Unique Key (The "Hash" the professor asked for)
        bytes32 productHash; 
        
        string productName;
        string species;
        string farmLocation;
        string farmerName;
        address farmerWallet;
        uint256 harvestWeight;
        int8 maxAllowedTemp; 
        int8 recordedTemp;   
        bool isSpoiled;      
        string distributorName;
        address distributorWallet;
        address buyerWallet;
        LifecyclePhase phase;
    }

    int8 public constant MIN_TEMP = -20;
    int8 public constant MAX_TEMP = 35;

    error ColdChain__InvalidBatchId(uint256 batchId);
    error ColdChain__InvalidPhaseTransition(LifecyclePhase current, LifecyclePhase required);
    error ColdChain__UnauthorizedAccess();
    error ColdChain__UnrealisticTemperature(int8 temp);

    address public immutable systemAdmin;
    uint256 public batchCounter;
    
    mapping(uint256 => ProductBatch) private batches;

    // UPGRADED EVENTS: Now emitting the cryptographic hash to the blockchain logs
    event BatchRegistered(uint256 indexed batchId, bytes32 indexed productHash, address farmerWallet);
    event LifecycleAdvanced(uint256 indexed batchId, bytes32 indexed newHash, LifecyclePhase newPhase);
    event ThermalBreachDetected(uint256 indexed batchId, bytes32 indexed productHash, string warningMessage);

    modifier onlyAdmin() {
        if (msg.sender != systemAdmin) revert ColdChain__UnauthorizedAccess();
        _;
    }

    constructor() {
        systemAdmin = msg.sender;
    }

    // STAGE 1: Registration
    function registerBatch(
        string memory _productName, string memory _species, string memory _farmLocation,
        string memory _farmerName, address _farmerWallet
    ) external onlyAdmin {
        batchCounter++;

        // CRYPTOGRAPHY STEP 1: Generate the Genesis Hash for this specific batch
        // We hash the ID, names, wallet, and the exact timestamp of creation.
        bytes32 genesisHash = keccak256(abi.encodePacked(
            batchCounter, _productName, _farmLocation, _farmerWallet, block.timestamp
        ));

        batches[batchCounter].batchId = batchCounter;
        batches[batchCounter].productHash = genesisHash; // Saving the unique key
        batches[batchCounter].productName = _productName;
        batches[batchCounter].species = _species;
        batches[batchCounter].farmLocation = _farmLocation;
        batches[batchCounter].farmerName = _farmerName;
        batches[batchCounter].farmerWallet = _farmerWallet;
        batches[batchCounter].phase = LifecyclePhase.Registered;

        emit BatchRegistered(batchCounter, genesisHash, _farmerWallet);
    }

    // STAGE 2: Harvest
    function logHarvestData(
        uint256 _batchId, uint256 _weight, int8 _maxAllowedTemp, 
        string memory _distributorName, address _distributorWallet
    ) external {
        if (_batchId == 0 || _batchId > batchCounter) revert ColdChain__InvalidBatchId(_batchId);
        ProductBatch storage batch = batches[_batchId];
        
        if (batch.phase != LifecyclePhase.Registered) revert ColdChain__InvalidPhaseTransition(batch.phase, LifecyclePhase.Registered);
        if (msg.sender != batch.farmerWallet) revert ColdChain__UnauthorizedAccess();
        if (_maxAllowedTemp < MIN_TEMP || _maxAllowedTemp > MAX_TEMP) revert ColdChain__UnrealisticTemperature(_maxAllowedTemp);

        batch.harvestWeight = _weight;
        batch.maxAllowedTemp = _maxAllowedTemp;
        batch.distributorName = _distributorName;
        batch.distributorWallet = _distributorWallet;
        batch.phase = LifecyclePhase.HarvestLogged;

        // CRYPTOGRAPHY STEP 2: The "Chain". We take the OLD hash, and mix it with the NEW data.
        batch.productHash = keccak256(abi.encodePacked(batch.productHash, _weight, _maxAllowedTemp, _distributorWallet));

        emit LifecycleAdvanced(_batchId, batch.productHash, LifecyclePhase.HarvestLogged);
    }

    // STAGE 3: Transit
    function initiateTransit(uint256 _batchId) external {
        if (_batchId == 0 || _batchId > batchCounter) revert ColdChain__InvalidBatchId(_batchId);
        ProductBatch storage batch = batches[_batchId];
        
        if (batch.phase != LifecyclePhase.HarvestLogged) revert ColdChain__InvalidPhaseTransition(batch.phase, LifecyclePhase.HarvestLogged);
        if (msg.sender != batch.distributorWallet) revert ColdChain__UnauthorizedAccess();

        batch.phase = LifecyclePhase.InTransit;
        
        // CRYPTOGRAPHY STEP 3: Hash updated to reflect transit status
        batch.productHash = keccak256(abi.encodePacked(batch.productHash, "TRANSIT_STARTED", block.timestamp));

        emit LifecycleAdvanced(_batchId, batch.productHash, LifecyclePhase.InTransit);
    }

    // STAGE 4: Arrival
    function recordArrivalAndTemperature(uint256 _batchId, int8 _transitTemperature, address _buyerWallet) external {
        if (_batchId == 0 || _batchId > batchCounter) revert ColdChain__InvalidBatchId(_batchId);
        ProductBatch storage batch = batches[_batchId];
        
        if (batch.phase != LifecyclePhase.InTransit) revert ColdChain__InvalidPhaseTransition(batch.phase, LifecyclePhase.InTransit);
        if (msg.sender != batch.distributorWallet) revert ColdChain__UnauthorizedAccess();
        if (_transitTemperature < MIN_TEMP || _transitTemperature > MAX_TEMP) revert ColdChain__UnrealisticTemperature(_transitTemperature);

        batch.recordedTemp = _transitTemperature;
        batch.buyerWallet = _buyerWallet;
        batch.phase = LifecyclePhase.Arrived;

        // CRYPTOGRAPHY STEP 4: Lock the final temperature into the hash
        batch.productHash = keccak256(abi.encodePacked(batch.productHash, _transitTemperature, _buyerWallet));

        if (_transitTemperature > batch.maxAllowedTemp) {
            batch.isSpoiled = true;
            // Also update hash to permanently reflect spoiled status
            batch.productHash = keccak256(abi.encodePacked(batch.productHash, "SPOILED"));
            emit ThermalBreachDetected(_batchId, batch.productHash, "WARNING: Safe thermal threshold exceeded.");
        }

        emit LifecycleAdvanced(_batchId, batch.productHash, LifecyclePhase.Arrived);
    }

    // STAGE 5: Authentication
    function authenticateQuality(uint256 _batchId) external {
        if (_batchId == 0 || _batchId > batchCounter) revert ColdChain__InvalidBatchId(_batchId);
        ProductBatch storage batch = batches[_batchId];
        
        if (batch.phase != LifecyclePhase.Arrived) revert ColdChain__InvalidPhaseTransition(batch.phase, LifecyclePhase.Arrived);
        if (msg.sender != batch.buyerWallet) revert ColdChain__UnauthorizedAccess();

        batch.phase = LifecyclePhase.QualityAuthenticated;
        
        // CRYPTOGRAPHY STEP 5: Final sealing hash
        batch.productHash = keccak256(abi.encodePacked(batch.productHash, "AUTHENTICATED", msg.sender));

        emit LifecycleAdvanced(_batchId, batch.productHash, LifecyclePhase.QualityAuthenticated);
    }
    
    function getBatchDetails(uint256 _batchId) external view returns (ProductBatch memory) {
        if (_batchId == 0 || _batchId > batchCounter) revert ColdChain__InvalidBatchId(_batchId);
        return batches[_batchId];
    }
}