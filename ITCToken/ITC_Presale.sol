// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts-upgradeable/token/ERC20/IERC20Upgradeable.sol";
import "@openzeppelin/contracts-upgradeable/token/ERC20/utils/SafeERC20Upgradeable.sol";
import "@openzeppelin/contracts-upgradeable/security/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/security/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

contract ITCPresale is Initializable, OwnableUpgradeable, UUPSUpgradeable, PausableUpgradeable, ReentrancyGuardUpgradeable {
    using SafeERC20Upgradeable for IERC20Upgradeable;

    IERC20Upgradeable public ITC;
    IERC20Upgradeable public T2TO;
    IERC20Upgradeable public PYUSD;
    address public fundsWallet;

    uint256 public constant presaleSupply = 1_000_000 * 1e18;
    uint256 public totalSold;
    uint256 public startTime;
    uint256 public endTime;

    uint256 public phase1Length;
    uint256 public phase2Length;
    uint256 public phase3Length;

    uint256 public pricePhase1; // 6 decimals
    uint256 public pricePhase2;
    uint256 public pricePhase3;
    uint256 public ethPriceUSDC; // 6 decimals

    enum PaymentToken {ETH, T2TO, PYUSD}
    mapping(address => uint256) public bought;
    event TokensBought(address buyer, uint256 amount, PaymentToken method, uint256 paid, uint256 price);

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        address itcToken,
        address t2toToken,
        address pyusdToken,
        address _fundsWallet,
        uint256 _phase1Length,
        uint256 _phase2Length,
        uint256 _phase3Length,
        uint256 _pricePhase1,
        uint256 _pricePhase2,
        uint256 _pricePhase3,
        uint256 _ethPriceUSDC
    ) public initializer {
        __Ownable_init(msg.sender);
        __UUPSUpgradeable_init();
        __Pausable_init();
        __ReentrancyGuard_init();

        ITC = IERC20Upgradeable(itcToken);
        T2TO = IERC20Upgradeable(t2toToken);
        PYUSD = IERC20Upgradeable(pyusdToken);
        fundsWallet = _fundsWallet;

        phase1Length = _phase1Length; // 180 days
        phase2Length = _phase2Length; // 90 days
        phase3Length = _phase3Length; // 95 days

        pricePhase1 = _pricePhase1;   // e.g., 50 * 1e4 ($0.50)
        pricePhase2 = _pricePhase2;   // e.g., 75 * 1e4 ($0.75)
        pricePhase3 = _pricePhase3;   // e.g., 90 * 1e4 ($0.90)

        ethPriceUSDC = _ethPriceUSDC; // e.g., 4302550000

        startTime = block.timestamp;
        endTime = block.timestamp + _phase1Length + _phase2Length + _phase3Length;
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    function setPrices(uint256 _pricePhase1, uint256 _pricePhase2, uint256 _pricePhase3) external onlyOwner {
        pricePhase1 = _pricePhase1;
        pricePhase2 = _pricePhase2;
        pricePhase3 = _pricePhase3;
    }

    function setEthPriceUSDC(uint256 _ethPriceUSDC) external onlyOwner {
        ethPriceUSDC = _ethPriceUSDC;
    }

    function getCurrentUSDCPrice() public view returns (uint256) {
        uint256 elapsed = block.timestamp - startTime;
        if (elapsed < phase1Length) return pricePhase1;
        if (elapsed < phase1Length + phase2Length) return pricePhase2;
        if (elapsed < phase1Length + phase2Length + phase3Length) return pricePhase3;
        revert("Presale ended");
    }

    function buyWithETH(uint256 tokenAmount) external payable nonReentrant whenNotPaused {
        require(block.timestamp >= startTime && block.timestamp < endTime, "Presale not active");
        require(totalSold + tokenAmount <= presaleSupply, "Exceeds presale supply");
        require(tokenAmount > 0, "Zero amount");

        uint256 priceUSDC = getCurrentUSDCPrice();
        uint256 totalUSDC = priceUSDC * tokenAmount / 1e18;
        uint256 ethRequired = (totalUSDC * 1e18) / ethPriceUSDC;

        require(msg.value >= ethRequired, "Insufficient ETH sent");
        ITC.safeTransfer(msg.sender, tokenAmount);
        bought[msg.sender] += tokenAmount;
        totalSold += tokenAmount;
        payable(fundsWallet).transfer(msg.value);
        emit TokensBought(msg.sender, tokenAmount, PaymentToken.ETH, msg.value, priceUSDC);
    }

    function buyWithToken(PaymentToken payToken, uint256 tokenAmount) external nonReentrant whenNotPaused {
        require(block.timestamp >= startTime && block.timestamp < endTime, "Presale not active");
        require(totalSold + tokenAmount <= presaleSupply, "Exceeds presale supply");
        require(tokenAmount > 0, "Zero amount");
        uint256 priceUSDC = getCurrentUSDCPrice();
        uint256 totalUSDC = priceUSDC * tokenAmount / 1e18;

        IERC20Upgradeable payment;
        if (payToken == PaymentToken.T2TO) {
            payment = T2TO;
        } else if (payToken == PaymentToken.PYUSD) {
            payment = PYUSD;
        } else {
            revert("Invalid payment token");
        }
        require(payment.balanceOf(msg.sender) >= totalUSDC * 1e12, "Insufficient balance");
        payment.safeTransferFrom(msg.sender, fundsWallet, totalUSDC * 1e12);
        ITC.safeTransfer(msg.sender, tokenAmount);
        bought[msg.sender] += tokenAmount;
        totalSold += tokenAmount;
        emit TokensBought(msg.sender, tokenAmount, payToken, totalUSDC, priceUSDC);
    }

    function pause() external onlyOwner { _pause(); }
    function unpause() external onlyOwner { _unpause(); }
    function emergencyWithdrawERC20(address token, uint256 amount) external onlyOwner {
        IERC20Upgradeable(token).safeTransfer(owner(), amount);
    }
    function emergencyWithdrawETH() external onlyOwner {
        uint256 bal = address(this).balance;
        payable(owner()).transfer(bal);
    }
}
