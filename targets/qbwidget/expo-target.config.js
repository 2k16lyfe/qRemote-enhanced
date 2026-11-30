/** @type {import('@bacons/apple-targets/app.plugin').ConfigFunction} */
module.exports = (config) => ({
  type: "widget",
  name: "QBWidget",
  displayName: "qRemote Widget",
  deploymentTarget: "17.0",
  bundleIdentifier: ".widget",
});
